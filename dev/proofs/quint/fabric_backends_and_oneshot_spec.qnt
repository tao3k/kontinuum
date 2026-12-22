// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/FabricBackendsAndOneshotSpec.lean`.
// POO-unified Axes E-H: SRFI-226 One-Shot N:M Async Staging / Tree-Race / Zero-GC,
// macOS TB5 librdma, Linux RoCEv2/IB libibverbs, and Huawei Ascend DaVinci P2P + 8 delta mutants.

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
  var parkedFibers: int
  var pinnedCarriers: int
  var leasedArenaSlots: int
  var checkedOutSlabs: int
  var unwindReentryFaults: int
  var treeRaceWins: int
  var cancelledTickets: int
  var vsyncQuantumHarvested: int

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
    parkedFibers' = 0,
    pinnedCarriers' = 0,
    leasedArenaSlots' = 0,
    checkedOutSlabs' = 0,
    unwindReentryFaults' = 0,
    treeRaceWins' = 0,
    cancelledTickets' = 0,
    vsyncQuantumHarvested' = 0,
  }

  action quarantineFaultedAscendDie: bool = all {
    (ascendQuarantinedDies < 4),
    ascendQuarantinedDies' = (ascendQuarantinedDies + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes, roceDoorbells' = roceDoorbells,
    roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots,
    checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested,
  }

  action postBatchedDoorbell(batchN: int): bool = all {
    (batchN >= 1),
    (batchN <= 32),
    roceDoorbells' = (roceDoorbells + 1),
    roceWrsPosted' = (roceWrsPosted + batchN),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested,
  }

  action tbFiveReloadSessionStaticMr: bool = all {
    tbFiveMrCount' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots,
    checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested,
  }

  action resumeOneshotTicketCas: bool = all {
    ticketState' = (if ((ticketState == 0)) 1 else ticketState),
    ticketResumeWins' = (if ((ticketState == 0)) (ticketResumeWins + 1) else ticketResumeWins),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested,
  }

  action rejectLinearDmaClone: bool = all {
    linearCloneBlocked' = (linearCloneBlocked + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState,
    ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots,
    checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested,
  }

  action resetOneshotTicket: bool = all {
    (ticketState == 1),
    ticketState' = 0,
    ticketResumeWins' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested,
  }

  action parkAsyncStagingFiber: bool = all {
    (parkedFibers < 64),
    parkedFibers' = (parkedFibers + 1),
    leasedArenaSlots' = (leasedArenaSlots + 1),
    checkedOutSlabs' = (checkedOutSlabs + 1),
    pinnedCarriers' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState,
    ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins,
    cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested,
  }

  action harvestVsyncQuantumResume(batchN: int): bool = all {
    (batchN >= 1),
    (batchN <= 32),
    (batchN <= parkedFibers),
    parkedFibers' = (parkedFibers - batchN),
    leasedArenaSlots' = (leasedArenaSlots - batchN),
    checkedOutSlabs' = (checkedOutSlabs - batchN),
    vsyncQuantumHarvested' = batchN,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState,
    ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, pinnedCarriers' = pinnedCarriers, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets,
  }

  action cancelTreeRaceTicket: bool = all {
    (parkedFibers > 0),
    parkedFibers' = (parkedFibers - 1),
    leasedArenaSlots' = (leasedArenaSlots - 1),
    checkedOutSlabs' = (checkedOutSlabs - 1),
    cancelledTickets' = (cancelledTickets + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState,
    ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, pinnedCarriers' = pinnedCarriers, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, vsyncQuantumHarvested' = vsyncQuantumHarvested,
  }

  action runTreeRaceSpeculativeQuorum(fanout: int): bool = all {
    (fanout >= 2),
    ((parkedFibers + fanout) <= 64),
    treeRaceWins' = (treeRaceWins + 1),
    cancelledTickets' = (cancelledTickets + (fanout - 1)),
    vsyncQuantumHarvested' = 1,
    pinnedCarriers' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState,
    ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, leasedArenaSlots' = leasedArenaSlots,
    checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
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
    parkAsyncStagingFiber,
    {
      nondet batchN = oneOf(Set(1, 8, 32))
      harvestVsyncQuantumResume(batchN)
    },
    cancelTreeRaceTicket,
    {
      nondet fanout = oneOf(Set(2, 4))
      runTreeRaceSpeculativeQuorum(fanout)
    },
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
    (pinnedCarriers == 0),
    (unwindReentryFaults == 0),
    (parkedFibers >= 0),
    (leasedArenaSlots == parkedFibers),
    (checkedOutSlabs == parkedFibers),
    (vsyncQuantumHarvested <= 32),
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
      .then(parkAsyncStagingFiber)
      .then(parkAsyncStagingFiber)
      .then(cancelTreeRaceTicket)
      .then(harvestVsyncQuantumResume(1))
      .then(runTreeRaceSpeculativeQuorum(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (parkedFibers == 0),
    (leasedArenaSlots == 0),
    (checkedOutSlabs == 0),
    (unwindReentryFaults == 0),
    (pinnedCarriers == 0),
    (treeRaceWins == 1),
    (cancelledTickets == 4),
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
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested,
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
    parkAsyncStagingFiber,
    {
      nondet batchN = oneOf(Set(1, 8, 32))
      harvestVsyncQuantumResume(batchN)
    },
    cancelTreeRaceTicket,
    {
      nondet fanout = oneOf(Set(2, 4))
      runTreeRaceSpeculativeQuorum(fanout)
    },
  }

  run positiveBackendsAndOneshotLifecycleTest =
    init
      .then(resumeOneshotTicketCas)
      .then(resumeOneshotTicketCas)
      .then(rejectLinearDmaClone)
      .then(parkAsyncStagingFiber)
      .then(parkAsyncStagingFiber)
      .then(cancelTreeRaceTicket)
      .then(harvestVsyncQuantumResume(1))
      .then(runTreeRaceSpeculativeQuorum(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (parkedFibers == 0),
    (leasedArenaSlots == 0),
    (checkedOutSlabs == 0),
    (unwindReentryFaults == 0),
    (pinnedCarriers == 0),
    (treeRaceWins == 1),
    (cancelledTickets == 4),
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
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots,
    checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested,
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
    parkAsyncStagingFiber,
    {
      nondet batchN = oneOf(Set(1, 8, 32))
      harvestVsyncQuantumResume(batchN)
    },
    cancelTreeRaceTicket,
    {
      nondet fanout = oneOf(Set(2, 4))
      runTreeRaceSpeculativeQuorum(fanout)
    },
  }

  run positiveBackendsAndOneshotLifecycleTest =
    init
      .then(resumeOneshotTicketCas)
      .then(resumeOneshotTicketCas)
      .then(rejectLinearDmaClone)
      .then(parkAsyncStagingFiber)
      .then(parkAsyncStagingFiber)
      .then(cancelTreeRaceTicket)
      .then(harvestVsyncQuantumResume(1))
      .then(runTreeRaceSpeculativeQuorum(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (parkedFibers == 0),
    (leasedArenaSlots == 0),
    (checkedOutSlabs == 0),
    (unwindReentryFaults == 0),
    (pinnedCarriers == 0),
    (treeRaceWins == 1),
    (cancelledTickets == 4),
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
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots,
    checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested,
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
      .then(parkAsyncStagingFiber)
      .then(parkAsyncStagingFiber)
      .then(cancelTreeRaceTicket)
      .then(harvestVsyncQuantumResume(1))
      .then(runTreeRaceSpeculativeQuorum(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (parkedFibers == 0),
    (leasedArenaSlots == 0),
    (checkedOutSlabs == 0),
    (unwindReentryFaults == 0),
    (pinnedCarriers == 0),
    (treeRaceWins == 1),
    (cancelledTickets == 4),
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
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested,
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
      .then(parkAsyncStagingFiber)
      .then(parkAsyncStagingFiber)
      .then(cancelTreeRaceTicket)
      .then(harvestVsyncQuantumResume(1))
      .then(runTreeRaceSpeculativeQuorum(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (parkedFibers == 0),
    (leasedArenaSlots == 0),
    (checkedOutSlabs == 0),
    (unwindReentryFaults == 0),
    (pinnedCarriers == 0),
    (treeRaceWins == 1),
    (cancelledTickets == 4),
    (tbFiveMrCount == 1),
    (roceDoorbells == 1),
    (roceWrsPosted == 16),
    (ascendQuarantinedDies == 1)
  })
}

module neg_cancel_leaks_arena_slot {
  import fabric_backends_and_oneshot_base.*

  action cancelTreeRaceTicket__mut: bool = all {
    (parkedFibers > 0),
    parkedFibers' = (parkedFibers - 1),
    leasedArenaSlots' = leasedArenaSlots,
    checkedOutSlabs' = (checkedOutSlabs - 1),
    cancelledTickets' = (cancelledTickets + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState,
    ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, pinnedCarriers' = pinnedCarriers, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, vsyncQuantumHarvested' = vsyncQuantumHarvested,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    tbFiveReloadSessionStaticMr,
    resumeOneshotTicketCas,
    rejectLinearDmaClone,
    resetOneshotTicket,
    parkAsyncStagingFiber,
    {
      nondet batchN = oneOf(Set(1, 8, 32))
      harvestVsyncQuantumResume(batchN)
    },
    cancelTreeRaceTicket__mut,
    {
      nondet fanout = oneOf(Set(2, 4))
      runTreeRaceSpeculativeQuorum(fanout)
    },
  }

  run positiveBackendsAndOneshotLifecycleTest =
    init
      .then(resumeOneshotTicketCas)
      .then(resumeOneshotTicketCas)
      .then(rejectLinearDmaClone)
      .then(parkAsyncStagingFiber)
      .then(parkAsyncStagingFiber)
      .then(cancelTreeRaceTicket)
      .then(harvestVsyncQuantumResume(1))
      .then(runTreeRaceSpeculativeQuorum(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (parkedFibers == 0),
    (leasedArenaSlots == 0),
    (checkedOutSlabs == 0),
    (unwindReentryFaults == 0),
    (pinnedCarriers == 0),
    (treeRaceWins == 1),
    (cancelledTickets == 4),
    (tbFiveMrCount == 1),
    (roceDoorbells == 1),
    (roceWrsPosted == 16),
    (ascendQuarantinedDies == 1)
  })
}

module neg_blocking_carrier_pins_core {
  import fabric_backends_and_oneshot_base.*

  action bugPinCarrierDuringAsyncIo: bool = all {
    pinnedCarriers' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState,
    ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, leasedArenaSlots' = leasedArenaSlots,
    checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested,
  }

  action step = any {
    baseStep,
    bugPinCarrierDuringAsyncIo,
  }

  run positiveBackendsAndOneshotLifecycleTest =
    init
      .then(resumeOneshotTicketCas)
      .then(resumeOneshotTicketCas)
      .then(rejectLinearDmaClone)
      .then(parkAsyncStagingFiber)
      .then(parkAsyncStagingFiber)
      .then(cancelTreeRaceTicket)
      .then(harvestVsyncQuantumResume(1))
      .then(runTreeRaceSpeculativeQuorum(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (parkedFibers == 0),
    (leasedArenaSlots == 0),
    (checkedOutSlabs == 0),
    (unwindReentryFaults == 0),
    (pinnedCarriers == 0),
    (treeRaceWins == 1),
    (cancelledTickets == 4),
    (tbFiveMrCount == 1),
    (roceDoorbells == 1),
    (roceWrsPosted == 16),
    (ascendQuarantinedDies == 1)
  })
}

module neg_cancel_leaks_scratch_slab {
  import fabric_backends_and_oneshot_base.*

  action cancelTreeRaceTicket__mut: bool = all {
    (parkedFibers > 0),
    parkedFibers' = (parkedFibers - 1),
    leasedArenaSlots' = (leasedArenaSlots - 1),
    checkedOutSlabs' = checkedOutSlabs,
    cancelledTickets' = (cancelledTickets + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState,
    ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, pinnedCarriers' = pinnedCarriers, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, vsyncQuantumHarvested' = vsyncQuantumHarvested,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    tbFiveReloadSessionStaticMr,
    resumeOneshotTicketCas,
    rejectLinearDmaClone,
    resetOneshotTicket,
    parkAsyncStagingFiber,
    {
      nondet batchN = oneOf(Set(1, 8, 32))
      harvestVsyncQuantumResume(batchN)
    },
    cancelTreeRaceTicket__mut,
    {
      nondet fanout = oneOf(Set(2, 4))
      runTreeRaceSpeculativeQuorum(fanout)
    },
  }

  run positiveBackendsAndOneshotLifecycleTest =
    init
      .then(resumeOneshotTicketCas)
      .then(resumeOneshotTicketCas)
      .then(rejectLinearDmaClone)
      .then(parkAsyncStagingFiber)
      .then(parkAsyncStagingFiber)
      .then(cancelTreeRaceTicket)
      .then(harvestVsyncQuantumResume(1))
      .then(runTreeRaceSpeculativeQuorum(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (parkedFibers == 0),
    (leasedArenaSlots == 0),
    (checkedOutSlabs == 0),
    (unwindReentryFaults == 0),
    (pinnedCarriers == 0),
    (treeRaceWins == 1),
    (cancelledTickets == 4),
    (tbFiveMrCount == 1),
    (roceDoorbells == 1),
    (roceWrsPosted == 16),
    (ascendQuarantinedDies == 1)
  })
}

module neg_dynamic_wind_reentry_crash {
  import fabric_backends_and_oneshot_base.*

  action bugTryFinallyAroundSrfi226Resume: bool = all {
    unwindReentryFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState,
    ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers,
    leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested,
  }

  action step = any {
    baseStep,
    bugTryFinallyAroundSrfi226Resume,
  }

  run positiveBackendsAndOneshotLifecycleTest =
    init
      .then(resumeOneshotTicketCas)
      .then(resumeOneshotTicketCas)
      .then(rejectLinearDmaClone)
      .then(parkAsyncStagingFiber)
      .then(parkAsyncStagingFiber)
      .then(cancelTreeRaceTicket)
      .then(harvestVsyncQuantumResume(1))
      .then(runTreeRaceSpeculativeQuorum(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(quarantineFaultedAscendDie)
      .expect(and {
    invAll,
    (ticketResumeWins == 1),
    (linearCloneBlocked == 1),
    (parkedFibers == 0),
    (leasedArenaSlots == 0),
    (checkedOutSlabs == 0),
    (unwindReentryFaults == 0),
    (pinnedCarriers == 0),
    (treeRaceWins == 1),
    (cancelledTickets == 4),
    (tbFiveMrCount == 1),
    (roceDoorbells == 1),
    (roceWrsPosted == 16),
    (ascendQuarantinedDies == 1)
  })
}
