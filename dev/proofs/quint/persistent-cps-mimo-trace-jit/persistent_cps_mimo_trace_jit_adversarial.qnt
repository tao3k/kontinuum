// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/PersistentCpsMimoAdversarialSpec.lean`.
// Red-Team vs Blue-Team Adversarial Suite for `persistent_cps_mimo_trace_jit.qnt`.

module persistent_cps_mimo_trace_jit_adversarial {
  import persistent_cps_mimo_trace_jit.* from "./persistent_cps_mimo_trace_jit"

  action injectUncheckedMutant(wgs: int, regs: int, sram: int, ep: int, extraDram: int, pktBytes: int, kvSplice: int, drift: int, occV: int, sramV: int, abaV: int, mimoV: int, gossipV: int, traceV: int, staleV: int, tcpPoisonV: int, incStaleV: int, meshPoisonV: int, swaWrapV: int, httpRecV: int, specRbV: int, backoffMsMut: int, backoffV: int): bool = all {
    launchedWgs' = wgs,
    kernelRegs' = regs,
    reqSramBytes' = sram,
    ticketEpoch' = ep,
    mimoExtraDramBytes' = extraDram,
    lastGossipPktBytes' = pktBytes,
    directKvSpliceCount' = kvSplice,
    strictDriftCount' = drift,
    peerBackoffMs' = backoffMsMut,
    occupancyViolations' = occV,
    sramOverflowViolations' = sramV,
    epochAbaViolations' = abaV,
    mimoDramBlowupViolations' = mimoV,
    gossipAdmissionViolations' = gossipV,
    traceDriftOrSpliceViolations' = traceV,
    staleBoundsSkipViolations' = staleV,
    tcpWirePoisonViolations' = tcpPoisonV,
    incrementalStaleViolations' = incStaleV,
    meshPoisonAdmittedViolations' = meshPoisonV,
    swaWrapViolations' = swaWrapV,
    httpReconcileViolations' = httpRecV,
    specRollbackViolations' = specRbV,
    antiEntropyBackoffViolations' = backoffV,
    hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, hiddenDim' = hiddenDim, chunkF' = chunkF,
    mimoPhaseSplit' = mimoPhaseSplit, kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch,
    super32IndexedNKv' = super32IndexedNKv, super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds, super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp,
    prefixPos' = prefixPos, cartridgeCount' = cartridgeCount, cartridgeConfidence' = cartridgeConfidence, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount, meshPeerErrorCount' = meshPeerErrorCount,
    swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerMaxBackoffMs' = peerMaxBackoffMs,
    antiEntropySelfHeals' = antiEntropySelfHeals,
  }

  run positiveDynamicHardwareChunkedCpsAndPostCompactionGossipTest =
    init
      .then(stepConfigureHardwareEnvelope(32, 2, 56, 32768))
      .then(stepScheduleChunkedCpsWave(64, 48, 4096, 8192, 1))
      .then(stepScheduleChunkedCpsWave(64, 48, 2048, 2048, 1))
      .then(stepAdmitMimoDarkSlot(true, false, false, 100400000))
      .then(stepCompactContext)
      .then(stepIngestGossipCartridge(300, true, 777, 3, 2, 8))
      .then(stepIngestGossipCartridge(228, false, 777, 3, 2, 8))
      .then(stepIngestGossipCartridge(228, true, 999, 3, 2, 8))
      .then(stepIngestGossipCartridge(228, true, 777, 1, 2, 8))
      .then(stepIngestGossipCartridge(228, true, 777, 3, 2, 8))
      .then(stepSingleWaveVerifyTrace(false, 10, 10))
      .expect(and {
    invAll,
    (hwCores == 32),
    (launchedWgs == 64),
    (reqSramBytes == 16384),
    (ticketEpoch == 2),
    (cartridgeCount == 1),
    (cartridgeConfidence == 4),
    (lastGossipPktBytes == 228),
    (directKvSpliceCount == 0)
  })

  run positiveStrictMismatchDemotesConfidenceWithoutDriftTest =
    init
      .then(stepIngestGossipCartridge(200, true, 777, 3, 2, 6))
      .then(stepSingleWaveVerifyTrace(false, 14, 10))
      .expect(and {
    invAll,
    (cartridgeConfidence == 2),
    (strictDriftCount == 0),
    (totalVerifiedSteps == 1)
  })

  run positiveQuotientCanonicalClassAcceptsEquivalentDraftTest =
    init
      .then(stepIngestGossipCartridge(200, true, 777, 2, 2, 6))
      .then(stepSingleWaveVerifyTrace(true, 11, 10))
      .expect(and {
    invAll,
    (cartridgeConfidence == 3),
    (directKvSpliceCount == 0),
    (totalVerifiedSteps == 1)
  })

  run positiveSuper32EpochFreshnessAndTcpWireReplayGuardTest =
    init
      .then(stepDispatchGqaSuper32(false))
      .then(stepAdvanceKvWriteEpoch)
      .then(stepDispatchGqaSuper32(false))
      .then(stepRebuildSuper32Envelopes)
      .then(stepDispatchGqaSuper32(false))
      .then(stepTcpPeerIngestTraceGossip(1, false, false, 200, true, 777, 3, 2, 8))
      .then(stepTcpPeerIngestTraceGossip(2, true, false, 200, true, 777, 3, 2, 8))
      .then(stepTcpPeerIngestTraceGossip(1, true, false, 200, true, 777, 3, 2, 8))
      .then(stepTcpPeerIngestTraceGossip(1, true, true, 200, true, 777, 3, 2, 8))
      .expect(and {
    invAll,
    (super32AnnihilatedWaves == 2),
    (super32FallbackWaves == 1),
    (super32BoundsEpoch == kvWriteEpoch),
    (cartridgeCount == 1),
    (tcpReplayRejectedCount == 1)
  })

  run positiveIncrementalSuper32AppendAndCompactionFallbackTest =
    init
      .then(stepAppendKvMonotonic(4))
      .then(stepIncrementalUpdateSuper32)
      .then(stepDispatchGqaSuper32(false))
      .then(stepCompactContext)
      .then(stepIncrementalUpdateSuper32)
      .then(stepDispatchGqaSuper32(false))
      .then(stepDispatchGqaSuper32(true))
      .expect(and {
    invAll,
    (super32IncrementalUpdates == 1),
    (super32FullRebuilds == 2),
    (super32AnnihilatedWaves == 2),
    (super32FallbackWaves == 1),
    (super32BoundsEpoch == kvWriteEpoch),
    (super32BoundsCompactionEpoch == kvCompactionEpoch)
  })

  run positiveMultiPeerPartitionRecoveryReconcileTest =
    init
      .then(stepReconcileMeshPeer(true, 1, true, false, 200, true, 777, 8, 8, 8))
      .then(stepReconcileMeshPeer(false, 1, false, false, 200, true, 777, 8, 8, 8))
      .then(stepReconcileMeshPeer(false, 1, true, false, 200, false, 777, 8, 8, 8))
      .then(stepReconcileMeshPeer(false, 1, true, false, 200, true, 777, 8, 8, 8))
      .then(stepReconcileMeshPeer(false, 1, true, true, 200, true, 777, 8, 8, 8))
      .expect(and {
    invAll,
    (meshPeerErrorCount == 1),
    (cartridgeCount == 1),
    (tcpReplayRejectedCount == 1),
    (meshPoisonAdmittedViolations == 0)
  })

  run positiveMultilayerSwaWrapFailClosedGlobalAnnihilatedTest =
    init
      .then(stepAppendKvMonotonic(32))
      .then(stepIncrementalUpdateSuper32)
      .then(stepDispatchMultiLayerSuper32(true, 128, 128))
      .then(stepDispatchMultiLayerSuper32(false, 4096, 0))
      .expect(and {
    invAll,
    (swaWrapFallbackCount == 1),
    (super32FallbackWaves == 1),
    (super32AnnihilatedWaves == 1),
    (swaWrapViolations == 0)
  })

  run positiveHttpTraceJitReconcileFirewallBoundsAndZeroPoisonTest =
    init
      .then(stepHttpTraceJitReconcile(1, true, 3, true, true, 0, 2))
      .then(stepHttpTraceJitReconcile(1, false, 20, true, true, 0, 2))
      .then(stepHttpTraceJitReconcile(1, false, 3, false, true, 0, 2))
      .then(stepHttpTraceJitReconcile(1, false, 3, true, true, 1, 2))
      .expect(and {
    invAll,
    (httpReconcileRejectedCount == 3),
    (meshPeerErrorCount == 1),
    (cartridgeCount == 2),
    (httpReconcileViolations == 0)
  })

  run positiveSpeculativeWaveIsolationAndRollbackRecoveryTest =
    init
      .then(stepSpeculativeWaveOrRollback(4, false))
      .then(stepSpeculativeWaveOrRollback(1, false))
      .then(stepSpeculativeWaveOrRollback(1, true))
      .then(stepIncrementalUpdateSuper32)
      .then(stepSpeculativeWaveOrRollback(1, false))
      .then(stepRebuildSuper32Envelopes)
      .then(stepSpeculativeWaveOrRollback(1, false))
      .expect(and {
    invAll,
    (specVerifyBypassCount == 1),
    (specRollbackCount == 1),
    (super32IncrementalUpdates == 0),
    (super32FullRebuilds == 2),
    (super32AnnihilatedWaves == 2),
    (super32FallbackWaves == 2),
    (specRollbackViolations == 0)
  })

  run positiveAntiEntropyBackoffAndSelfHealingTest =
    init
      .then(stepAntiEntropyPeerTick(false, 100, 0))
      .then(stepAntiEntropyPeerTick(false, 100, 0))
      .then(stepAntiEntropyPeerTick(false, 100, 0))
      .then(stepAntiEntropyPeerTick(true, 100, 2))
      .expect(and {
    invAll,
    (meshPeerErrorCount == 3),
    (peerConsecFailures == 0),
    (peerBackoffMs == 0),
    (antiEntropySelfHeals == 1),
    (cartridgeCount == 2),
    (antiEntropyBackoffViolations == 0)
  })

  run neg1OverOccupancyDeadlockCaughtTest =
    init
      .then(injectUncheckedMutant(65, 44, 16384, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invOccupancySafe) and not(invAll)))

  run neg2ChunkedSramOverflowCaughtTest =
    init
      .then(injectUncheckedMutant(16, 44, 49152, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invSramBudgetSafe) and not(invAll)))

  run neg3UnticketedEpochAbaCaughtTest =
    init
      .then(injectUncheckedMutant(16, 44, 16384, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invEpochMonotonicSafe) and not(invAll)))

  run neg4OffSpineMoeDramBlowupCaughtTest =
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 100400000, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invMimoZeroExtraDram) and not(invAll)))

  run neg5OversizedGossipFrameCaughtTest =
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 300, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invGossipBounded) and not(invAll)))

  run neg6DirectKvSpliceOrDriftCaughtTest =
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 228, 1, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invTraceZeroSpliceZeroDrift) and not(invAll)))

  run neg7StaleSuper32BoundsFalseSkipCaughtTest =
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invSuper32EpochFresh) and not(invAll)))

  run neg8TcpBadCrcOrPoisonTraceGossipCaughtTest =
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invTcpTraceWireSafe) and not(invAll)))

  run neg9IncrementalSuper32AfterCompactionCaughtTest =
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0))
      .expect((not(invSuper32IncrementalSafe) and not(invAll)))

  run neg10MeshPartitionByzantinePoisonCaughtTest =
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0))
      .expect((not(invMeshReconcileSafe) and not(invAll)))

  run neg11SwaWrapIncrementalOrRewriteCorruptCaughtTest =
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0))
      .expect((not(invSwaWrapSafe) and not(invAll)))

  run neg12HttpReconcileQuarantinedOrOversizedAdmittedCaughtTest =
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0))
      .expect((not(invHttpReconcileSafe) and not(invAll)))

  run neg13SpecRollbackReusedStaleSuper32EnvelopeCaughtTest =
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0))
      .expect((not(invSpecRollbackSafe) and not(invAll)))

  run neg14UnboundedAntiEntropyBackoffOrStuckPartitionCaughtTest =
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 16000, 1))
      .expect((not(invAntiEntropyBackoffSafe) and not(invAll)))
}
