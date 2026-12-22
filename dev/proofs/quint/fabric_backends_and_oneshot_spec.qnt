// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/FabricBackendsAndOneshotSpec.lean`.
// POO-unified Axes E-H: SRFI-226 One-Shot / SRFI-230 / Zero-GC, macOS TB5 librdma,
// Linux RoCEv2/IB libibverbs, and Huawei Ascend DaVinci P2P + 4 red-team delta mutants.

module fabric_backends_and_oneshot_base {
  var ascendUbPlaneContention: int
  var ascendSub512Fixpipe: int
  var ascendUnquarantinedDieFaults: int
  var ascendQuarantinedDies: int
  var rocePfcDeadlocks: int
  var roceQpMutexes: int
  var roceDoorbells: int
  var roceWrsPosted: int
  var tbFiveMrCount: int
  var tbFiveBridgeZeroBound: int
  var tbFiveTxRxMismatch: int
  var ticketState: int
  var ticketResumeWins: int
  var stwGcTriggered: int
  var movableDmaPtrs: int
  var linearCloneBlocked: int

  action init = all {
    ascendUbPlaneContention' = 0,
    ascendSub512Fixpipe' = 0,
    ascendUnquarantinedDieFaults' = 0,
    ascendQuarantinedDies' = 0,
    rocePfcDeadlocks' = 0,
    roceQpMutexes' = 0,
    roceDoorbells' = 0,
    roceWrsPosted' = 0,
    tbFiveMrCount' = 1,
    tbFiveBridgeZeroBound' = 0,
    tbFiveTxRxMismatch' = 0,
    ticketState' = 0,
    ticketResumeWins' = 0,
    stwGcTriggered' = 0,
    movableDmaPtrs' = 0,
    linearCloneBlocked' = 0,
  }

  action quarantineFaultedAscendDie: bool = all {
    (ascendQuarantinedDies < 4),
    ascendQuarantinedDies' = (ascendQuarantinedDies + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes, roceDoorbells' = roceDoorbells,
    roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked,
  }

  action postBatchedDoorbell(batchN: int): bool = all {
    (batchN >= 1),
    (batchN <= 32),
    roceDoorbells' = (roceDoorbells + 1),
    roceWrsPosted' = (roceWrsPosted + batchN),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked,
  }

  action tbFiveReloadSessionStaticMr: bool = all {
    tbFiveMrCount' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked,
  }

  action resumeOneshotTicketCas: bool = all {
    ticketState' = (if ((ticketState == 0)) 1 else ticketState),
    ticketResumeWins' = (if ((ticketState == 0)) (ticketResumeWins + 1) else ticketResumeWins),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked,
  }

  action rejectLinearDmaClone: bool = all {
    linearCloneBlocked' = (linearCloneBlocked + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState,
    ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
  }

  action resetOneshotTicket: bool = all {
    (ticketState == 1),
    ticketState' = 0,
    ticketResumeWins' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked,
  }

  action baseStep = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    tbFiveReloadSessionStaticMr,
    resumeOneshotTicketCas,
    rejectLinearDmaClone,
    resetOneshotTicket,
  }

  val invAscendP2pPlaneAndAlignmentSafe = and {
    (ascendUbPlaneContention == 0),
    (ascendSub512Fixpipe == 0),
    (ascendUnquarantinedDieFaults == 0)
  }
  val invRoceZeroPfcAndDoorbellAmortized = and {
    (rocePfcDeadlocks == 0),
    (roceQpMutexes == 0),
    (roceDoorbells <= roceWrsPosted)
  }
  val invTbFiveSingleMrAndRawIface = and {
    (tbFiveMrCount == 1),
    (tbFiveBridgeZeroBound == 0),
    (tbFiveTxRxMismatch == 0)
  }
  val invOneshotSrfiZeroGc = and {
    (stwGcTriggered == 0),
    (movableDmaPtrs == 0),
    (ticketResumeWins <= 1),
    ((ticketState == 1) implies (ticketResumeWins == 1))
  }

  val invAll = all {
    invAscendP2pPlaneAndAlignmentSafe,
    invRoceZeroPfcAndDoorbellAmortized,
    invTbFiveSingleMrAndRawIface,
    invOneshotSrfiZeroGc,
  }
}

module fabric_backends_and_oneshot_positive {
  import fabric_backends_and_oneshot_base.*
  export fabric_backends_and_oneshot_base.*

  action step = baseStep

  run positiveBackendsAndOneshotLifecycleTest =
    init
      .then(resumeOneshotTicketCas)
      .then(resumeOneshotTicketCas)
      .then(rejectLinearDmaClone)
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (tbFiveMrCount == 1),
    (roceDoorbells == 1),
    (roceWrsPosted == 16),
    (ascendQuarantinedDies == 1)
  })
}

module neg_oneshot_stw_gc_or_double_resume {
  import fabric_backends_and_oneshot_base.*

  action resumeOneshotTicketCas__mut: bool = all {
    ticketState' = (if ((ticketState == 0)) 1 else ticketState),
    ticketResumeWins' = (ticketResumeWins + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    tbFiveReloadSessionStaticMr,
    resumeOneshotTicketCas__mut,
    rejectLinearDmaClone,
    resetOneshotTicket,
  }

  run positiveBackendsAndOneshotLifecycleTest =
    init
      .then(resumeOneshotTicketCas)
      .then(resumeOneshotTicketCas)
      .then(rejectLinearDmaClone)
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (tbFiveMrCount == 1),
    (roceDoorbells == 1),
    (roceWrsPosted == 16),
    (ascendQuarantinedDies == 1)
  })
}

module neg_tb_five_mr_exhaustion_leak {
  import fabric_backends_and_oneshot_base.*

  action tbFiveReloadSessionStaticMr__mut: bool = all {
    tbFiveMrCount' = (tbFiveMrCount + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    tbFiveReloadSessionStaticMr__mut,
    resumeOneshotTicketCas,
    rejectLinearDmaClone,
    resetOneshotTicket,
  }

  run positiveBackendsAndOneshotLifecycleTest =
    init
      .then(resumeOneshotTicketCas)
      .then(resumeOneshotTicketCas)
      .then(rejectLinearDmaClone)
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (tbFiveMrCount == 1),
    (roceDoorbells == 1),
    (roceWrsPosted == 16),
    (ascendQuarantinedDies == 1)
  })
}

module neg_roce_pfc_pause_storm_deadlock {
  import fabric_backends_and_oneshot_base.*

  action bugTriggerRocePfcDeadlock: bool = all {
    rocePfcDeadlocks' = (rocePfcDeadlocks + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, roceQpMutexes' = roceQpMutexes, roceDoorbells' = roceDoorbells,
    roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked,
  }

  action step = any {
    baseStep,
    bugTriggerRocePfcDeadlock,
  }

  run positiveBackendsAndOneshotLifecycleTest =
    init
      .then(resumeOneshotTicketCas)
      .then(resumeOneshotTicketCas)
      .then(rejectLinearDmaClone)
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (tbFiveMrCount == 1),
    (roceDoorbells == 1),
    (roceWrsPosted == 16),
    (ascendQuarantinedDies == 1)
  })
}

module neg_ascend_sub512_or_ub_contention {
  import fabric_backends_and_oneshot_base.*

  action bugAscendSub512AndUbCollision: bool = all {
    ascendUbPlaneContention' = 1,
    ascendSub512Fixpipe' = 1,
    ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes, roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted,
    tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked,
  }

  action step = any {
    baseStep,
    bugAscendSub512AndUbCollision,
  }

  run positiveBackendsAndOneshotLifecycleTest =
    init
      .then(resumeOneshotTicketCas)
      .then(resumeOneshotTicketCas)
      .then(rejectLinearDmaClone)
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (tbFiveMrCount == 1),
    (roceDoorbells == 1),
    (roceWrsPosted == 16),
    (ascendQuarantinedDies == 1)
  })
}
