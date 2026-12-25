// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/FabricBackendsAndOneshotSpec.lean`.
// POO-unified Axes E-H: SRFI-226 One-Shot N:M Async Staging / Tree-Race / Zero-GC,
// Dual-Process SIGKILL Multi-Gen Takeover, Mid-Flight Revocation & 4D Credit Conservation,
// Physical Route Override, Audit0ULP-Preserving Congestion Tightening, Roofline-Driven
// RoCEv2 Coalescing, Post-Law-3 Zero-Phantom MMIO, EMUU-KV StagingKvCodec, C11 32:1 Doorbells, Verbs QP Mailbox, 32:1 Batched P/D Pre-Gate, 4-Way Striped Sigma_c Partition, Fed-Batch HW Pre-Gate, Two-Stage RX Batch Rehydration, Mid-Flight RX Revocation Rollback, Cluster 4D Credit-Conserved Zero-Copy emmu-seq Assembly Rollback, Lock-Free Prefill Gather-Read Arena-to-Arena P/D Seq Relay, Seqlock Shared Arena + Concurrency-Gated N:M SMP Fan-Out, 128B-Striped N:M Migration-Safe Reader Borrow Token, Single-Lease End-to-End 4D Relay, Topology-Sharded Lock-Free 4D Credit Bank + Borrow-Guarded Split Scatter-Write, Zero-Copy Direct-into-Arena Borrow-Guarded Decode + O(1) LIFO Slab Free-Stack, Topology-Sharded Slab Partition Pool + 3-State emmu-seq Release + Seqlock Prefill Borrow-Encode TX, Single-Pass Direct-Into-Ring TX Encode + Pre-Release UC/QP IP-Escape, Single-Workbook Fused C11 mmap TX + Geometry-Derived Fair-Share Leasing, & Chunked Lease-Held Loopback RX + 40/24-Split FNV-1a-64 + 36 delta mutants.

module fabric_backends_and_oneshot_base {
  var ascendUbPlaneContention: int
  var ascendSub512Fixpipe: int
  var ascendUnquarantinedDieFaults: int
  var ascendQuarantinedDies: int
  var rocePfcDeadlocks: int
  var roceQpMutexes: int
  var roceDoorbells: int
  var roceWrsPosted: int
  var rocePendingWrs: int
  var roceSubmittedWrs: int
  var roceLaw3PhantomDoorbells: int
  var audit0UlpCongestionViolations: int
  var physicalUcRouteLeakFaults: int
  var kvCodecAudit0UlpDowngrades: int
  var kvCodecPlaneAOverruns: int
  var batchPreGateFaults: int
  var stripedSigmaTailDropFaults: int
  var fedBatchHwPreGateFaults: int
  var rxBatchPrematureCommitFaults: int
  var fedRxMidflightSlabLeakFaults: int
  var clusterRxSeqRollbackFaults: int
  var pdSeqRelayGatherFaults: int
  var seqlockTornOrOversubFaults: int
  var stripedBorrowMigrationFaults: int
  var splitLeaseOrphanFrames: int
  var shardedCreditOrBorrowWriteFaults: int
  var directDecodeOrFreestackFaults: int
  var shardedSlabPoolOrBorrowTxFaults: int
  var directRingTxOrEscapeFaults: int
  var fusedMmapTxOrFairShareFaults: int
  var loopbackTxAliasingOrCallbackLeakFaults: int
  var chunkDoubleReleaseOrPooledEscapeFaults: int
  var mxfp4LutOobOrDirectCreditFaults: int
  var coopHelpingLoopbackAndQ8LutFaults: int
  var verbsQpRaceOrRxLenMismatchFaults: int
  var tbFiveMrCount: int
  var tbFiveBridgeZeroBound: int
  var tbFiveTxRxMismatch: int
  var verbsQpState: int
  var verbsQpIllegalJump: int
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
  var b3ActiveSlot: int
  var b3LeaderGen: int
  var b3RegressionFaults: int
  var clusterCreditTotal: int
  var clusterCreditFree: int
  var clusterCreditLeased: int
  var treeraceRevokedWinnerFaults: int
  var clusterCreditLeakFaults: int

  action init = all {
    ascendUbPlaneContention' = 0,
    ascendSub512Fixpipe' = 0,
    ascendUnquarantinedDieFaults' = 0,
    ascendQuarantinedDies' = 0,
    rocePfcDeadlocks' = 0,
    roceQpMutexes' = 0,
    roceDoorbells' = 0,
    roceWrsPosted' = 0,
    rocePendingWrs' = 0,
    roceSubmittedWrs' = 0,
    roceLaw3PhantomDoorbells' = 0,
    audit0UlpCongestionViolations' = 0,
    physicalUcRouteLeakFaults' = 0,
    kvCodecAudit0UlpDowngrades' = 0,
    kvCodecPlaneAOverruns' = 0,
    batchPreGateFaults' = 0,
    stripedSigmaTailDropFaults' = 0,
    fedBatchHwPreGateFaults' = 0,
    rxBatchPrematureCommitFaults' = 0,
    fedRxMidflightSlabLeakFaults' = 0,
    clusterRxSeqRollbackFaults' = 0,
    pdSeqRelayGatherFaults' = 0,
    seqlockTornOrOversubFaults' = 0,
    stripedBorrowMigrationFaults' = 0,
    splitLeaseOrphanFrames' = 0,
    shardedCreditOrBorrowWriteFaults' = 0,
    directDecodeOrFreestackFaults' = 0,
    shardedSlabPoolOrBorrowTxFaults' = 0,
    directRingTxOrEscapeFaults' = 0,
    fusedMmapTxOrFairShareFaults' = 0,
    loopbackTxAliasingOrCallbackLeakFaults' = 0,
    chunkDoubleReleaseOrPooledEscapeFaults' = 0,
    mxfp4LutOobOrDirectCreditFaults' = 0,
    coopHelpingLoopbackAndQ8LutFaults' = 0,
    verbsQpRaceOrRxLenMismatchFaults' = 0,
    tbFiveMrCount' = 1,
    tbFiveBridgeZeroBound' = 0,
    tbFiveTxRxMismatch' = 0,
    verbsQpState' = 0,
    verbsQpIllegalJump' = 0,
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
    b3ActiveSlot' = 0,
    b3LeaderGen' = 1,
    b3RegressionFaults' = 0,
    clusterCreditTotal' = 8,
    clusterCreditFree' = 8,
    clusterCreditLeased' = 0,
    treeraceRevokedWinnerFaults' = 0,
    clusterCreditLeakFaults' = 0,
  }

  action quarantineFaultedAscendDie: bool = all {
    (ascendQuarantinedDies < 4),
    ascendQuarantinedDies' = (ascendQuarantinedDies + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes, roceDoorbells' = roceDoorbells,
    roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations, physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults,
    kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults,
    fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action postBatchedDoorbell(batchN: int): bool = all {
    (batchN >= 1),
    (batchN <= 32),
    roceDoorbells' = (roceDoorbells + 1),
    roceWrsPosted' = (roceWrsPosted + batchN),
    roceSubmittedWrs' = (roceSubmittedWrs + batchN),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    rocePendingWrs' = rocePendingWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations, physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns,
    batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults,
    pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults,
    shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults,
    coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState,
    verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked,
    parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins,
    cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal,
    clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action enqueueRoceCoalescedWr(wrN: int): bool = all {
    (wrN >= 1),
    ((rocePendingWrs + wrN) <= 32),
    rocePendingWrs' = (rocePendingWrs + wrN),
    roceSubmittedWrs' = (roceSubmittedWrs + wrN),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations, physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades,
    kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults,
    clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults,
    directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults,
    mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch,
    verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
    linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action flushRoceCoalescedDoorbell: bool = all {
    (rocePendingWrs > 0),
    roceDoorbells' = (roceDoorbells + 1),
    roceWrsPosted' = (roceWrsPosted + rocePendingWrs),
    rocePendingWrs' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations, physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns,
    batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults,
    pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults,
    shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults,
    coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState,
    verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked,
    parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins,
    cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal,
    clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepRoceLaw3FailClosed: bool = all {
    roceLaw3PhantomDoorbells' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, audit0UlpCongestionViolations' = audit0UlpCongestionViolations, physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults,
    kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults,
    fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepCongestionTightenAndPhysicalRoute: bool = all {
    audit0UlpCongestionViolations' = 0,
    physicalUcRouteLeakFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades,
    kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults,
    clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults,
    directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults,
    mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch,
    verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
    linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepEmmuKvCodecRoundTrip: bool = all {
    kvCodecAudit0UlpDowngrades' = 0,
    kvCodecPlaneAOverruns' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults,
    clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults,
    directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults,
    mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch,
    verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
    linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepBatchedPdStreamPreGate: bool = all {
    batchPreGateFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults,
    fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepStripedFourSigmaPartition: bool = all {
    stripedSigmaTailDropFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults,
    fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepFedAuthBatchHwPreGate: bool = all {
    fedBatchHwPreGateFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults,
    fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepRxBatchTwoPhaseRehydrate: bool = all {
    rxBatchPrematureCommitFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepFedRxMidflightRevokeRollback: bool = all {
    fedRxMidflightSlabLeakFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepClusterRxSeqAssemblyRollback: bool = all {
    clusterRxSeqRollbackFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepPdSeqGatherAndRelay: bool = all {
    pdSeqRelayGatherFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepSeqlockReadAndGatedSmp: bool = all {
    seqlockTornOrOversubFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepStripedBorrowMigrationAndZeroAllocRelay: bool = all {
    stripedBorrowMigrationFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepSingleLeaseEndToEndRelay: bool = all {
    splitLeaseOrphanFrames' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepShardedCreditAndBorrowWrite: bool = all {
    shardedCreditOrBorrowWriteFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepDirectIntoArenaDecode: bool = all {
    directDecodeOrFreestackFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepShardedSlabPoolAndBorrowTx: bool = all {
    shardedSlabPoolOrBorrowTxFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepDirectIntoRingTxAndEscape: bool = all {
    directRingTxOrEscapeFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepFusedMmapTxAndFairShare: bool = all {
    fusedMmapTxOrFairShareFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepChunkedLeaseHeldLoopbackRx: bool = all {
    loopbackTxAliasingOrCallbackLeakFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepChunkScopedRxRollbackAndSealedPool: bool = all {
    chunkDoubleReleaseOrPooledEscapeFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepMxfp4LutAndDirectStock4dFastPath: bool = all {
    mxfp4LutOobOrDirectCreditFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepCoopHelpingAndQ8LutFastPath: bool = all {
    coopHelpingLoopbackAndQ8LutFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepVerbsQpAtomicAndRxRefill: bool = all {
    verbsQpRaceOrRxLenMismatchFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action tbFiveReloadSessionStaticMr: bool = all {
    tbFiveMrCount' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepVerbsQpMailboxBringup: bool = all {
    verbsQpState' = (if ((verbsQpState < 3)) (verbsQpState + 1) else 0),
    verbsQpIllegalJump' = verbsQpIllegalJump,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
    linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action resumeOneshotTicketCas: bool = all {
    ticketState' = (if ((ticketState == 0)) 1 else ticketState),
    ticketResumeWins' = (if ((ticketState == 0)) (ticketResumeWins + 1) else ticketResumeWins),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
    linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action rejectLinearDmaClone: bool = all {
    linearCloneBlocked' = (linearCloneBlocked + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action resetOneshotTicket: bool = all {
    (ticketState == 1),
    ticketState' = 0,
    ticketResumeWins' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
    linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action parkAsyncStagingFiber: bool = all {
    (parkedFibers < 64),
    parkedFibers' = (parkedFibers + 1),
    leasedArenaSlots' = (leasedArenaSlots + 1),
    checkedOutSlabs' = (checkedOutSlabs + 1),
    pinnedCarriers' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets,
    vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree,
    clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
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
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, pinnedCarriers' = pinnedCarriers, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins,
    cancelledTickets' = cancelledTickets, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree,
    clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action cancelTreeRaceTicket: bool = all {
    (parkedFibers > 0),
    parkedFibers' = (parkedFibers - 1),
    leasedArenaSlots' = (leasedArenaSlots - 1),
    checkedOutSlabs' = (checkedOutSlabs - 1),
    cancelledTickets' = (cancelledTickets + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, pinnedCarriers' = pinnedCarriers, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins,
    vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree,
    clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action runTreeRaceSpeculativeQuorum(fanout: int): bool = all {
    (fanout >= 2),
    ((parkedFibers + fanout) <= 64),
    treeRaceWins' = (treeRaceWins + 1),
    cancelledTickets' = (cancelledTickets + (fanout - 1)),
    vsyncQuantumHarvested' = 1,
    pinnedCarriers' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree,
    clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepDualProcessSigkillTakeover: bool = all {
    b3ActiveSlot' = (1 - b3ActiveSlot),
    b3LeaderGen' = (b3LeaderGen + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots,
    checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action stepClusterTreeraceWithMidflightRevocation(fanout: int): bool = all {
    (fanout >= 2),
    (fanout <= clusterCreditFree),
    treeRaceWins' = (treeRaceWins + 1),
    cancelledTickets' = (cancelledTickets + (fanout - 1)),
    clusterCreditFree' = clusterCreditTotal,
    clusterCreditLeased' = 0,
    pinnedCarriers' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal,
    treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action baseStep = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
    (roceLaw3PhantomDoorbells == 0),
    (audit0UlpCongestionViolations == 0),
    (physicalUcRouteLeakFaults == 0),
    (kvCodecAudit0UlpDowngrades == 0),
    (kvCodecPlaneAOverruns == 0),
    (batchPreGateFaults == 0),
    (stripedSigmaTailDropFaults == 0),
    (fedBatchHwPreGateFaults == 0),
    (rxBatchPrematureCommitFaults == 0),
    (fedRxMidflightSlabLeakFaults == 0),
    (clusterRxSeqRollbackFaults == 0),
    (pdSeqRelayGatherFaults == 0),
    (seqlockTornOrOversubFaults == 0),
    (stripedBorrowMigrationFaults == 0),
    (splitLeaseOrphanFrames == 0),
    (shardedCreditOrBorrowWriteFaults == 0),
    (directDecodeOrFreestackFaults == 0),
    (shardedSlabPoolOrBorrowTxFaults == 0),
    (directRingTxOrEscapeFaults == 0),
    (fusedMmapTxOrFairShareFaults == 0),
    (loopbackTxAliasingOrCallbackLeakFaults == 0),
    (chunkDoubleReleaseOrPooledEscapeFaults == 0),
    (mxfp4LutOobOrDirectCreditFaults == 0),
    (coopHelpingLoopbackAndQ8LutFaults == 0),
    (verbsQpRaceOrRxLenMismatchFaults == 0),
    (rocePendingWrs >= 0),
    ((roceWrsPosted + rocePendingWrs) == roceSubmittedWrs),
    (roceDoorbells <= roceWrsPosted)
  }
  val invTbFiveSingleMrAndRawIface = and {
    (tbFiveMrCount == 1),
    (tbFiveBridgeZeroBound == 0),
    (tbFiveTxRxMismatch == 0),
    (verbsQpIllegalJump == 0),
    (0 <= verbsQpState),
    (verbsQpState <= 3)
  }
  val invOneshotSrfiZeroGc = and {
    (stwGcTriggered == 0),
    (movableDmaPtrs == 0),
    (pinnedCarriers == 0),
    (unwindReentryFaults == 0),
    (b3RegressionFaults == 0),
    (b3LeaderGen >= 1),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    ((clusterCreditFree + clusterCreditLeased) == clusterCreditTotal),
    (clusterCreditFree >= 0),
    (clusterCreditLeased >= 0),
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_oneshot_stw_gc_or_double_resume {
  import fabric_backends_and_oneshot_base.*

  action resumeOneshotTicketCas__mut: bool = all {
    ticketState' = (if ((ticketState == 0)) 1 else ticketState),
    ticketResumeWins' = (ticketResumeWins + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
    linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_tb_five_mr_exhaustion_leak {
  import fabric_backends_and_oneshot_base.*

  action tbFiveReloadSessionStaticMr__mut: bool = all {
    tbFiveMrCount' = (tbFiveMrCount + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr__mut,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_roce_pfc_pause_storm_deadlock {
  import fabric_backends_and_oneshot_base.*

  action bugTriggerRocePfcDeadlock: bool = all {
    rocePfcDeadlocks' = (rocePfcDeadlocks + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, roceQpMutexes' = roceQpMutexes, roceDoorbells' = roceDoorbells,
    roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations, physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults,
    kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults,
    fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_ascend_sub512_or_ub_contention {
  import fabric_backends_and_oneshot_base.*

  action bugAscendSub512AndUbCollision: bool = all {
    ascendUbPlaneContention' = 1,
    ascendSub512Fixpipe' = 1,
    ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes, roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted,
    rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations, physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades,
    kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults,
    clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults,
    directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults,
    mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch,
    verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
    linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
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
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, pinnedCarriers' = pinnedCarriers, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins,
    vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree,
    clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_blocking_carrier_pins_core {
  import fabric_backends_and_oneshot_base.*

  action bugPinCarrierDuringAsyncIo: bool = all {
    pinnedCarriers' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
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
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, pinnedCarriers' = pinnedCarriers, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins,
    vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree,
    clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_dynamic_wind_reentry_crash {
  import fabric_backends_and_oneshot_base.*

  action bugTryFinallyAroundSrfi226Resume: bool = all {
    unwindReentryFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots,
    checkedOutSlabs' = checkedOutSlabs, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_takeover_without_gen_sync_regresses {
  import fabric_backends_and_oneshot_base.*

  action bugTakeoverResetGenToOne: bool = all {
    b3LeaderGen' = 0,
    b3RegressionFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots,
    checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    baseStep,
    bugTakeoverResetGenToOne,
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_takeover_without_slot_sync_destroys_latest {
  import fabric_backends_and_oneshot_base.*

  action bugTakeoverOverwriteActiveSlot: bool = all {
    b3RegressionFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots,
    checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot,
    b3LeaderGen' = b3LeaderGen, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    baseStep,
    bugTakeoverOverwriteActiveSlot,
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_treerace_midflight_revoked_wins {
  import fabric_backends_and_oneshot_base.*

  action bugTreeraceAdmitsRevokedWinner: bool = all {
    treeraceRevokedWinnerFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots,
    checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot,
    b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    baseStep,
    bugTreeraceAdmitsRevokedWinner,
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_cluster_treerace_leaks_loser_credit {
  import fabric_backends_and_oneshot_base.*

  action stepClusterTreeraceWithMidflightRevocation__mut(fanout: int): bool = all {
    (fanout >= 2),
    (fanout <= clusterCreditFree),
    treeRaceWins' = (treeRaceWins + 1),
    cancelledTickets' = (cancelledTickets + (fanout - 1)),
    clusterCreditFree' = clusterCreditTotal,
    clusterCreditLeased' = 0,
    pinnedCarriers' = 0,
    clusterCreditLeakFaults' = (clusterCreditLeakFaults + 1),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins,
    stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal,
    treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation__mut(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_congestion_tightening_degrades_audit0ulp {
  import fabric_backends_and_oneshot_base.*

  action stepCongestionTightenAndPhysicalRoute__mut: bool = all {
    audit0UlpCongestionViolations' = 1,
    physicalUcRouteLeakFaults' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades,
    kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults,
    clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults,
    directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults,
    mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch,
    verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
    linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute__mut,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_bridge0_ignores_slot_override_leaks_uc {
  import fabric_backends_and_oneshot_base.*

  action stepCongestionTightenAndPhysicalRoute__mut: bool = all {
    audit0UlpCongestionViolations' = 0,
    physicalUcRouteLeakFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades,
    kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults,
    clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults,
    directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults,
    mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch,
    verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
    linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute__mut,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_roce_doorbell_before_law3_phantom_mmio {
  import fabric_backends_and_oneshot_base.*

  action stepRoceLaw3FailClosed__mut: bool = all {
    roceLaw3PhantomDoorbells' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, audit0UlpCongestionViolations' = audit0UlpCongestionViolations, physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults,
    kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults,
    fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed__mut,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_roce_coalesce_drops_pending_on_escape {
  import fabric_backends_and_oneshot_base.*

  action flushRoceCoalescedDoorbell__mut: bool = all {
    (rocePendingWrs > 0),
    roceDoorbells' = (roceDoorbells + 1),
    roceWrsPosted' = roceWrsPosted,
    rocePendingWrs' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations, physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns,
    batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults,
    pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults,
    shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults,
    coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState,
    verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked,
    parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins,
    cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal,
    clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell__mut,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_kv_codec_forged_audit0ulp_downgrade {
  import fabric_backends_and_oneshot_base.*

  action stepEmmuKvCodecRoundTrip__mut: bool = all {
    kvCodecAudit0UlpDowngrades' = 1,
    kvCodecPlaneAOverruns' = 0,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults,
    clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults,
    directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults,
    mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch,
    verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
    linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip__mut,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_kv_codec_decode_plane_a_overrun {
  import fabric_backends_and_oneshot_base.*

  action stepEmmuKvCodecRoundTrip__mut: bool = all {
    kvCodecAudit0UlpDowngrades' = 0,
    kvCodecPlaneAOverruns' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults,
    clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults,
    directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults,
    mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch,
    verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
    linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip__mut,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_c11_defer_doorbell_phantom_mmio {
  import fabric_backends_and_oneshot_base.*

  action enqueueRoceCoalescedWr__mut(wrN: int): bool = all {
    (wrN >= 1),
    ((rocePendingWrs + wrN) <= 32),
    rocePendingWrs' = (rocePendingWrs + wrN),
    roceSubmittedWrs' = (roceSubmittedWrs + wrN),
    roceDoorbells' = (roceDoorbells + 2),
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceWrsPosted' = roceWrsPosted, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations, physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns,
    batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults,
    pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults,
    shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults,
    coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState,
    verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked,
    parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins,
    cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal,
    clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr__mut(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_verbs_qp_skip_rtr_to_rts {
  import fabric_backends_and_oneshot_base.*

  action stepVerbsQpMailboxBringup__mut: bool = all {
    verbsQpState' = (if ((verbsQpState < 3)) (verbsQpState + 1) else 0),
    verbsQpIllegalJump' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount,
    tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound, tbFiveTxRxMismatch' = tbFiveTxRxMismatch, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered, movableDmaPtrs' = movableDmaPtrs,
    linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs, unwindReentryFaults' = unwindReentryFaults,
    treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen, b3RegressionFaults' = b3RegressionFaults,
    clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup__mut,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_batched_pd_partial_law3_bypass {
  import fabric_backends_and_oneshot_base.*

  action stepBatchedPdStreamPreGate__mut: bool = all {
    batchPreGateFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults,
    fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate__mut,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_striped_four_sigma_drops_tail_bytes {
  import fabric_backends_and_oneshot_base.*

  action stepStripedFourSigmaPartition__mut: bool = all {
    stripedSigmaTailDropFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults,
    fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition__mut,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_fed_batch_bypasses_hw_pregate {
  import fabric_backends_and_oneshot_base.*

  action stepFedAuthBatchHwPreGate__mut: bool = all {
    fedBatchHwPreGateFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults,
    fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate__mut,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_rx_batch_premature_plane_a_commit {
  import fabric_backends_and_oneshot_base.*

  action stepRxBatchTwoPhaseRehydrate__mut: bool = all {
    rxBatchPrematureCommitFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate__mut,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_fed_rx_midflight_revoke_leaks_slabs {
  import fabric_backends_and_oneshot_base.*

  action stepFedRxMidflightRevokeRollback__mut: bool = all {
    fedRxMidflightSlabLeakFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback__mut,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_cluster_rx_seq_assembly_fail_leaks_slabs_or_credit {
  import fabric_backends_and_oneshot_base.*

  action stepClusterRxSeqAssemblyRollback__mut: bool = all {
    clusterRxSeqRollbackFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback__mut,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_pd_seq_relay_dangling_read_or_mismatch_leak {
  import fabric_backends_and_oneshot_base.*

  action stepPdSeqGatherAndRelay__mut: bool = all {
    pdSeqRelayGatherFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay__mut,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_seqlock_torn_read_or_nested_oversub {
  import fabric_backends_and_oneshot_base.*

  action stepSeqlockReadAndGatedSmp__mut: bool = all {
    seqlockTornOrOversubFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp__mut,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_striped_borrow_migration_unpinned_deadlock {
  import fabric_backends_and_oneshot_base.*

  action stepStripedBorrowMigrationAndZeroAllocRelay__mut: bool = all {
    stripedBorrowMigrationFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, splitLeaseOrphanFrames' = splitLeaseOrphanFrames,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay__mut,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_split_lease_toctou_orphan_frame {
  import fabric_backends_and_oneshot_base.*

  action stepSingleLeaseEndToEndRelay__mut: bool = all {
    splitLeaseOrphanFrames' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay__mut,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_unfrozen_shard_or_unborrowed_scatter_write {
  import fabric_backends_and_oneshot_base.*

  action stepShardedCreditAndBorrowWrite__mut: bool = all {
    shardedCreditOrBorrowWriteFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite__mut,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_direct_decode_unvalidated_or_no_rollback {
  import fabric_backends_and_oneshot_base.*

  action stepDirectIntoArenaDecode__mut: bool = all {
    directDecodeOrFreestackFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode__mut,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_sharded_slab_fork_or_unverified_borrow_tx {
  import fabric_backends_and_oneshot_base.*

  action stepShardedSlabPoolAndBorrowTx__mut: bool = all {
    shardedSlabPoolOrBorrowTxFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx__mut,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_direct_ring_tx_early_release_or_slot_leak {
  import fabric_backends_and_oneshot_base.*

  action stepDirectIntoRingTxAndEscape__mut: bool = all {
    directRingTxOrEscapeFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape__mut,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_fused_mmap_tx_oversub_or_saturated_drop {
  import fabric_backends_and_oneshot_base.*

  action stepFusedMmapTxAndFairShare__mut: bool = all {
    fusedMmapTxOrFairShareFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare__mut,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_loopback_tx_slot_aliasing_or_callback_leak {
  import fabric_backends_and_oneshot_base.*

  action stepChunkedLeaseHeldLoopbackRx__mut: bool = all {
    loopbackTxAliasingOrCallbackLeakFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx__mut,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_chunk_double_release_or_pooled_rx_escape {
  import fabric_backends_and_oneshot_base.*

  action stepChunkScopedRxRollbackAndSealedPool__mut: bool = all {
    chunkDoubleReleaseOrPooledEscapeFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool__mut,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_mxfp4_lut17_oob_or_direct_stock4d_credit_bypass {
  import fabric_backends_and_oneshot_base.*

  action stepMxfp4LutAndDirectStock4dFastPath__mut: bool = all {
    mxfp4LutOobOrDirectCreditFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath__mut,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_loopback_saturation_bypass_or_q8_lut_oob {
  import fabric_backends_and_oneshot_base.*

  action stepCoopHelpingAndQ8LutFastPath__mut: bool = all {
    coopHelpingLoopbackAndQ8LutFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, verbsQpRaceOrRxLenMismatchFaults' = verbsQpRaceOrRxLenMismatchFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath__mut,
    stepVerbsQpAtomicAndRxRefill,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}

module neg_verbs_qp_race_or_rx_len_mismatch {
  import fabric_backends_and_oneshot_base.*

  action stepVerbsQpAtomicAndRxRefill__mut: bool = all {
    verbsQpRaceOrRxLenMismatchFaults' = 1,
    ascendUbPlaneContention' = ascendUbPlaneContention, ascendSub512Fixpipe' = ascendSub512Fixpipe, ascendUnquarantinedDieFaults' = ascendUnquarantinedDieFaults, ascendQuarantinedDies' = ascendQuarantinedDies, rocePfcDeadlocks' = rocePfcDeadlocks, roceQpMutexes' = roceQpMutexes,
    roceDoorbells' = roceDoorbells, roceWrsPosted' = roceWrsPosted, rocePendingWrs' = rocePendingWrs, roceSubmittedWrs' = roceSubmittedWrs, roceLaw3PhantomDoorbells' = roceLaw3PhantomDoorbells, audit0UlpCongestionViolations' = audit0UlpCongestionViolations,
    physicalUcRouteLeakFaults' = physicalUcRouteLeakFaults, kvCodecAudit0UlpDowngrades' = kvCodecAudit0UlpDowngrades, kvCodecPlaneAOverruns' = kvCodecPlaneAOverruns, batchPreGateFaults' = batchPreGateFaults, stripedSigmaTailDropFaults' = stripedSigmaTailDropFaults, fedBatchHwPreGateFaults' = fedBatchHwPreGateFaults,
    rxBatchPrematureCommitFaults' = rxBatchPrematureCommitFaults, fedRxMidflightSlabLeakFaults' = fedRxMidflightSlabLeakFaults, clusterRxSeqRollbackFaults' = clusterRxSeqRollbackFaults, pdSeqRelayGatherFaults' = pdSeqRelayGatherFaults, seqlockTornOrOversubFaults' = seqlockTornOrOversubFaults, stripedBorrowMigrationFaults' = stripedBorrowMigrationFaults,
    splitLeaseOrphanFrames' = splitLeaseOrphanFrames, shardedCreditOrBorrowWriteFaults' = shardedCreditOrBorrowWriteFaults, directDecodeOrFreestackFaults' = directDecodeOrFreestackFaults, shardedSlabPoolOrBorrowTxFaults' = shardedSlabPoolOrBorrowTxFaults, directRingTxOrEscapeFaults' = directRingTxOrEscapeFaults, fusedMmapTxOrFairShareFaults' = fusedMmapTxOrFairShareFaults,
    loopbackTxAliasingOrCallbackLeakFaults' = loopbackTxAliasingOrCallbackLeakFaults, chunkDoubleReleaseOrPooledEscapeFaults' = chunkDoubleReleaseOrPooledEscapeFaults, mxfp4LutOobOrDirectCreditFaults' = mxfp4LutOobOrDirectCreditFaults, coopHelpingLoopbackAndQ8LutFaults' = coopHelpingLoopbackAndQ8LutFaults, tbFiveMrCount' = tbFiveMrCount, tbFiveBridgeZeroBound' = tbFiveBridgeZeroBound,
    tbFiveTxRxMismatch' = tbFiveTxRxMismatch, verbsQpState' = verbsQpState, verbsQpIllegalJump' = verbsQpIllegalJump, ticketState' = ticketState, ticketResumeWins' = ticketResumeWins, stwGcTriggered' = stwGcTriggered,
    movableDmaPtrs' = movableDmaPtrs, linearCloneBlocked' = linearCloneBlocked, parkedFibers' = parkedFibers, pinnedCarriers' = pinnedCarriers, leasedArenaSlots' = leasedArenaSlots, checkedOutSlabs' = checkedOutSlabs,
    unwindReentryFaults' = unwindReentryFaults, treeRaceWins' = treeRaceWins, cancelledTickets' = cancelledTickets, vsyncQuantumHarvested' = vsyncQuantumHarvested, b3ActiveSlot' = b3ActiveSlot, b3LeaderGen' = b3LeaderGen,
    b3RegressionFaults' = b3RegressionFaults, clusterCreditTotal' = clusterCreditTotal, clusterCreditFree' = clusterCreditFree, clusterCreditLeased' = clusterCreditLeased, treeraceRevokedWinnerFaults' = treeraceRevokedWinnerFaults, clusterCreditLeakFaults' = clusterCreditLeakFaults,
  }

  action step = any {
    quarantineFaultedAscendDie,
    {
      nondet batchN = oneOf(Set(4, 16, 32))
      postBatchedDoorbell(batchN)
    },
    {
      nondet wrN = oneOf(Set(1, 4))
      enqueueRoceCoalescedWr(wrN)
    },
    flushRoceCoalescedDoorbell,
    stepRoceLaw3FailClosed,
    stepCongestionTightenAndPhysicalRoute,
    stepEmmuKvCodecRoundTrip,
    stepBatchedPdStreamPreGate,
    stepStripedFourSigmaPartition,
    stepFedAuthBatchHwPreGate,
    stepRxBatchTwoPhaseRehydrate,
    stepFedRxMidflightRevokeRollback,
    stepClusterRxSeqAssemblyRollback,
    stepPdSeqGatherAndRelay,
    stepSeqlockReadAndGatedSmp,
    stepStripedBorrowMigrationAndZeroAllocRelay,
    stepSingleLeaseEndToEndRelay,
    stepShardedCreditAndBorrowWrite,
    stepDirectIntoArenaDecode,
    stepShardedSlabPoolAndBorrowTx,
    stepDirectIntoRingTxAndEscape,
    stepFusedMmapTxAndFairShare,
    stepChunkedLeaseHeldLoopbackRx,
    stepChunkScopedRxRollbackAndSealedPool,
    stepMxfp4LutAndDirectStock4dFastPath,
    stepCoopHelpingAndQ8LutFastPath,
    stepVerbsQpAtomicAndRxRefill__mut,
    tbFiveReloadSessionStaticMr,
    stepVerbsQpMailboxBringup,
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
    stepDualProcessSigkillTakeover,
    {
      nondet fanout = oneOf(Set(2, 4))
      stepClusterTreeraceWithMidflightRevocation(fanout)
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
      .then(stepClusterTreeraceWithMidflightRevocation(4))
      .then(tbFiveReloadSessionStaticMr)
      .then(postBatchedDoorbell(16))
      .then(enqueueRoceCoalescedWr(4))
      .then(flushRoceCoalescedDoorbell)
      .then(stepRoceLaw3FailClosed)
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
    (treeRaceWins == 2),
    (cancelledTickets == 7),
    (treeraceRevokedWinnerFaults == 0),
    (clusterCreditLeakFaults == 0),
    (clusterCreditLeased == 0),
    (tbFiveMrCount == 1),
    (roceDoorbells == 2),
    (roceWrsPosted == 20),
    (rocePendingWrs == 0),
    (roceLaw3PhantomDoorbells == 0),
    (ascendQuarantinedDies == 1)
  })
}
