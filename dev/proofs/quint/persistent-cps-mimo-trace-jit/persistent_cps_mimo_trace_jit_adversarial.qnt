// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Team vs Blue-Team Adversarial Suite for:
//   `persistent_cps_mimo_trace_jit.qnt`
// Includes 10 Positive Closed-Loop Lifecycle Runs + 14 Negative-Control Mutants ([NEG 1..14]).

module persistent_cps_mimo_trace_jit_adversarial {
  import persistent_cps_mimo_trace_jit.* from "./persistent_cps_mimo_trace_jit"

  // Mutant helper: bypasses Blue-Team admission guards to verify invariants catch every attack.
  action injectUncheckedMutant(
      wgs: int, regs: int, sram: int, ep: int, extraDram: int,
      pktBytes: int, kvSplice: int, drift: int,
      occV: int, sramV: int, abaV: int, mimoV: int, gossipV: int, traceV: int,
      staleV: int, tcpPoisonV: int, incStaleV: int, meshPoisonV: int,
      swaWrapV: int, httpRecV: int,
      specRbV: int, backoffMsMut: int, backoffV: int): bool = all {
    hwCores' = hwCores,
    hwKRes' = hwKRes,
    hwMaxRegs' = hwMaxRegs,
    hwSramBudget' = hwSramBudget,
    launchedWgs' = wgs,
    kernelRegs' = regs,
    reqSramBytes' = sram,
    hiddenDim' = hiddenDim,
    chunkF' = chunkF,
    ticketEpoch' = ep,
    mimoExtraDramBytes' = extraDram,
    mimoPhaseSplit' = mimoPhaseSplit,
    kvWriteEpoch' = kvWriteEpoch,
    kvCompactionEpoch' = kvCompactionEpoch,
    kvLen' = kvLen,
    super32BoundsEpoch' = super32BoundsEpoch,
    super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch,
    super32IndexedNKv' = super32IndexedNKv,
    super32IncrementalUpdates' = super32IncrementalUpdates,
    super32FullRebuilds' = super32FullRebuilds,
    super32AnnihilatedWaves' = super32AnnihilatedWaves,
    super32FallbackWaves' = super32FallbackWaves,
    localModelFp' = localModelFp,
    prefixPos' = prefixPos,
    cartridgeCount' = cartridgeCount,
    cartridgeConfidence' = cartridgeConfidence,
    lastGossipPktBytes' = pktBytes,
    directKvSpliceCount' = kvSplice,
    strictDriftCount' = drift,
    totalVerifiedSteps' = totalVerifiedSteps,
    tcpReplayRejectedCount' = tcpReplayRejectedCount,
    meshPeerErrorCount' = meshPeerErrorCount,
    swaWrapFallbackCount' = swaWrapFallbackCount,
    httpReconcileRejectedCount' = httpReconcileRejectedCount,
    specVerifyBypassCount' = specVerifyBypassCount,
    specRollbackCount' = specRollbackCount,
    peerConsecFailures' = peerConsecFailures,
    peerBackoffMs' = backoffMsMut,
    peerMaxBackoffMs' = peerMaxBackoffMs,
    antiEntropySelfHeals' = antiEntropySelfHeals,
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
  }

  // ---- 6 Positive Closed-Loop Lifecycle Runs ----

  run positiveDynamicHardwareChunkedCpsAndPostCompactionGossipTest = {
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
      .expect(
        invAll and
        (hwCores == 32) and
        (launchedWgs == 64) and
        (reqSramBytes == 16384) and
        (ticketEpoch == 2) and
        (cartridgeCount == 1) and
        (cartridgeConfidence == 4) and
        (lastGossipPktBytes == 228) and
        (directKvSpliceCount == 0)
      )
  }

  run positiveStrictMismatchDemotesConfidenceWithoutDriftTest = {
    init
      .then(stepIngestGossipCartridge(200, true, 777, 3, 2, 6))
      .then(stepSingleWaveVerifyTrace(false, 14, 10))
      .expect(
        invAll and
        (cartridgeConfidence == 2) and
        (strictDriftCount == 0) and
        (totalVerifiedSteps == 1)
      )
  }

  run positiveQuotientCanonicalClassAcceptsEquivalentDraftTest = {
    init
      .then(stepIngestGossipCartridge(200, true, 777, 2, 2, 6))
      .then(stepSingleWaveVerifyTrace(true, 11, 10))
      .expect(
        invAll and
        (cartridgeConfidence == 3) and
        (directKvSpliceCount == 0) and
        (totalVerifiedSteps == 1)
      )
  }

  run positiveSuper32EpochFreshnessAndTcpWireReplayGuardTest = {
    init
      .then(stepDispatchGqaSuper32(false))
      .then(stepAdvanceKvWriteEpoch)
      .then(stepDispatchGqaSuper32(false))
      .then(stepRebuildSuper32Envelopes)
      .then(stepDispatchGqaSuper32(false))
      .then(stepTcpPeerIngestTraceGossip(1, false, false, 200, true, 777, 3, 2, 8))
      .then(stepTcpPeerIngestTraceGossip(2, true,  false, 200, true, 777, 3, 2, 8))
      .then(stepTcpPeerIngestTraceGossip(1, true,  false, 200, true, 777, 3, 2, 8))
      .then(stepTcpPeerIngestTraceGossip(1, true,  true,  200, true, 777, 3, 2, 8))
      .expect(
        invAll and
        (super32AnnihilatedWaves == 2) and
        (super32FallbackWaves == 1) and
        (super32BoundsEpoch == kvWriteEpoch) and
        (cartridgeCount == 1) and
        (tcpReplayRejectedCount == 1)
      )
  }

  run positiveIncrementalSuper32AppendAndCompactionFallbackTest = {
    init
      // Monotonic append -> incremental O(1) tail update succeeds
      .then(stepAppendKvMonotonic(4))
      .then(stepIncrementalUpdateSuper32)
      .then(stepDispatchGqaSuper32(false))
      // Compaction bumps kvCompactionEpoch -> incremental update strictly rejected!
      .then(stepCompactContext)
      .then(stepIncrementalUpdateSuper32)
      // Dispatch without autoRebuild falls back cleanly to full reference
      .then(stepDispatchGqaSuper32(false))
      // Dispatch with autoRebuild detects compaction mismatch and triggers full rebuild
      .then(stepDispatchGqaSuper32(true))
      .expect(
        invAll and
        (super32IncrementalUpdates == 1) and
        (super32FullRebuilds == 2) and
        (super32AnnihilatedWaves == 2) and
        (super32FallbackWaves == 1) and
        (super32BoundsEpoch == kvWriteEpoch) and
        (super32BoundsCompactionEpoch == kvCompactionEpoch)
      )
  }

  run positiveMultiPeerPartitionRecoveryReconcileTest = {
    init
      // Peer 1 unreachable (timeout/500) -> explicit peer error recorded
      .then(stepReconcileMeshPeer(true, 1, true, false, 200, true, 777, 8, 8, 8))
      // Peer 2 Byzantine (forged seal & bad CRC) -> rejected, zero poison
      .then(stepReconcileMeshPeer(false, 1, false, false, 200, true, 777, 8, 8, 8))
      .then(stepReconcileMeshPeer(false, 1, true, false, 200, false, 777, 8, 8, 8))
      // Peer 3 honest -> admitted cleanly; immediate replay rejected
      .then(stepReconcileMeshPeer(false, 1, true, false, 200, true, 777, 8, 8, 8))
      .then(stepReconcileMeshPeer(false, 1, true, true, 200, true, 777, 8, 8, 8))
      .expect(
        invAll and
        (meshPeerErrorCount == 1) and
        (cartridgeCount == 1) and
        (tcpReplayRejectedCount == 1) and
        (meshPoisonAdmittedViolations == 0)
      )
  }

  run positiveMultilayerSwaWrapFailClosedGlobalAnnihilatedTest = {
    init
      // Grow kvLen past SWA window (128 -> 160 > 128) and sync global envelopes
      .then(stepAppendKvMonotonic(32))
      .then(stepIncrementalUpdateSuper32)
      // SWA layer (cap=128, win=128) MUST fail closed (fallback + swaWrapFallbackCount)
      .then(stepDispatchMultiLayerSuper32(true, 128, 128))
      // Global layer (cap=4096, win=0) independently hits Super32 annihilation
      .then(stepDispatchMultiLayerSuper32(false, 4096, 0))
      .expect(
        invAll and
        (swaWrapFallbackCount == 1) and
        (super32FallbackWaves == 1) and
        (super32AnnihilatedWaves == 1) and
        (swaWrapViolations == 0)
      )
  }

  run positiveHttpTraceJitReconcileFirewallBoundsAndZeroPoisonTest = {
    init
      // Quarantined tenant -> 403 rejected
      .then(stepHttpTraceJitReconcile(1, true, 3, true, true, 0, 2))
      // Oversized peer list (20 > 16) -> 400 rejected
      .then(stepHttpTraceJitReconcile(1, false, 20, true, true, 0, 2))
      // Malformed peer entry -> 400 rejected
      .then(stepHttpTraceJitReconcile(1, false, 3, false, true, 0, 2))
      // Valid non-quarantined 3-peer request with 1 failed peer & 2 honest new cartridges -> 200
      .then(stepHttpTraceJitReconcile(1, false, 3, true, true, 1, 2))
      .expect(
        invAll and
        (httpReconcileRejectedCount == 3) and
        (meshPeerErrorCount == 1) and
        (cartridgeCount == 2) and
        (httpReconcileViolations == 0)
      )
  }

  run positiveSpeculativeWaveIsolationAndRollbackRecoveryTest = {
    init
      // B=4 speculative verify wave bypasses Super32 cleanly without touching envelopes
      .then(stepSpeculativeWaveOrRollback(4, false))
      // B=1 decode wave on fresh envelopes hits Super32 annihilation
      .then(stepSpeculativeWaveOrRollback(1, false))
      // Draft rejection rollback bumps compaction epoch -> incremental blocked, B=1 falls back
      .then(stepSpeculativeWaveOrRollback(1, true))
      .then(stepIncrementalUpdateSuper32)
      .then(stepSpeculativeWaveOrRollback(1, false))
      // Full rebuild restores Super32 admission on rolled-back length
      .then(stepRebuildSuper32Envelopes)
      .then(stepSpeculativeWaveOrRollback(1, false))
      .expect(
        invAll and
        (specVerifyBypassCount == 1) and
        (specRollbackCount == 1) and
        (super32IncrementalUpdates == 0) and
        (super32FullRebuilds == 2) and
        (super32AnnihilatedWaves == 2) and
        (super32FallbackWaves == 2) and
        (specRollbackViolations == 0)
      )
  }

  run positiveAntiEntropyBackoffAndSelfHealingTest = {
    init
      // 3 consecutive partition failures: 100 -> 200 -> 400 (bounded <= 8000)
      .then(stepAntiEntropyPeerTick(false, 100, 0))
      .then(stepAntiEntropyPeerTick(false, 100, 0))
      .then(stepAntiEntropyPeerTick(false, 100, 0))
      // Partition heals -> immediate reset to 0 + honest cartridge admission + selfHeal++
      .then(stepAntiEntropyPeerTick(true, 100, 2))
      .expect(
        invAll and
        (meshPeerErrorCount == 3) and
        (peerConsecFailures == 0) and
        (peerBackoffMs == 0) and
        (antiEntropySelfHeals == 1) and
        (cartridgeCount == 2) and
        (antiEntropyBackoffViolations == 0)
      )
  }

  // ---- 14 Red-Team Negative-Control Mutants ([NEG 1..14]) ----

  run neg1OverOccupancyDeadlockCaughtTest = {
    init
      .then(injectUncheckedMutant(65, 44, 16384, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invOccupancySafe) and not(invAll))
  }

  run neg2ChunkedSramOverflowCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 49152, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invSramBudgetSafe) and not(invAll))
  }

  run neg3UnticketedEpochAbaCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invEpochMonotonicSafe) and not(invAll))
  }

  run neg4OffSpineMoeDramBlowupCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 100400000, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invMimoZeroExtraDram) and not(invAll))
  }

  run neg5OversizedGossipFrameCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 300, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invGossipBounded) and not(invAll))
  }

  run neg6DirectKvSpliceOrDriftCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 228, 1, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invTraceZeroSpliceZeroDrift) and not(invAll))
  }

  run neg7StaleSuper32BoundsFalseSkipCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invSuper32EpochFresh) and not(invAll))
  }

  run neg8TcpBadCrcOrPoisonTraceGossipCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invTcpTraceWireSafe) and not(invAll))
  }

  run neg9IncrementalSuper32AfterCompactionCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0))
      .expect(not(invSuper32IncrementalSafe) and not(invAll))
  }

  run neg10MeshPartitionByzantinePoisonCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0))
      .expect(not(invMeshReconcileSafe) and not(invAll))
  }

  run neg11SwaWrapIncrementalOrRewriteCorruptCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0))
      .expect(not(invSwaWrapSafe) and not(invAll))
  }

  run neg12HttpReconcileQuarantinedOrOversizedAdmittedCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0))
      .expect(not(invHttpReconcileSafe) and not(invAll))
  }

  run neg13SpecRollbackReusedStaleSuper32EnvelopeCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0))
      .expect(not(invSpecRollbackSafe) and not(invAll))
  }

  run neg14UnboundedAntiEntropyBackoffOrStuckPartitionCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 16000, 1))
      .expect(not(invAntiEntropyBackoffSafe) and not(invAll))
  }
}
