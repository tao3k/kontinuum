// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Team vs Blue-Team Adversarial Suite for:
//   `persistent_cps_mimo_trace_jit.qnt`
// Includes 4 Positive Closed-Loop Lifecycle Runs + 8 Negative-Control Mutants ([NEG 1..8]).

module persistent_cps_mimo_trace_jit_adversarial {
  import persistent_cps_mimo_trace_jit.* from "./persistent_cps_mimo_trace_jit"

  // Mutant helper: bypasses Blue-Team admission guards to verify invariants catch every attack.
  action injectUncheckedMutant(
      wgs: int, regs: int, sram: int, ep: int, extraDram: int,
      pktBytes: int, kvSplice: int, drift: int,
      occV: int, sramV: int, abaV: int, mimoV: int, gossipV: int, traceV: int,
      staleV: int, tcpPoisonV: int): bool = all {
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
    super32BoundsEpoch' = super32BoundsEpoch,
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
    occupancyViolations' = occV,
    sramOverflowViolations' = sramV,
    epochAbaViolations' = abaV,
    mimoDramBlowupViolations' = mimoV,
    gossipAdmissionViolations' = gossipV,
    traceDriftOrSpliceViolations' = traceV,
    staleBoundsSkipViolations' = staleV,
    tcpWirePoisonViolations' = tcpPoisonV,
  }

  // ---- 4 Positive Closed-Loop Lifecycle Runs ----

  run positiveDynamicHardwareChunkedCpsAndPostCompactionGossipTest = {
    init
      // Discover 32-core silicon envelope dynamically (no hardcoded 19)
      .then(stepConfigureHardwareEnvelope(32, 2, 56, 32768))
      // Reject oversized SRAM chunk (H=4096, chunkF=8192 -> 49152 > 32768) fail-closed
      .then(stepScheduleChunkedCpsWave(64, 48, 4096, 8192, 1))
      // Admit valid chunked FFN (H=2048, chunkF=2048 -> 16384 <= 32768)
      .then(stepScheduleChunkedCpsWave(64, 48, 2048, 2048, 1))
      // Phase-split MIMO dark-slot multiplexing (0 extra DRAM)
      .then(stepAdmitMimoDarkSlot(true, false, false, 100400000))
      // Compact context (prefix resets to 0)
      .then(stepCompactContext)
      // Reject forged gossip frames (oversized, bad seal, wrong modelFp, low hitCount)
      .then(stepIngestGossipCartridge(300, true, 777, 3, 2, 8))
      .then(stepIngestGossipCartridge(228, false, 777, 3, 2, 8))
      .then(stepIngestGossipCartridge(228, true, 999, 3, 2, 8))
      .then(stepIngestGossipCartridge(228, true, 777, 1, 2, 8))
      // Admit valid <= 256B gossip cartridge & verify single-wave strict hit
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
      // Token 11 and Token 10 share canonicalClass(11) == canonicalClass(10) == 10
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
      // Fresh Super32 dispatch succeeds with annihilation
      .then(stepDispatchGqaSuper32(false))
      // KV write bumps epoch -> stale bounds cleanly fall back to full reference (autoRebuild=false)
      .then(stepAdvanceKvWriteEpoch)
      .then(stepDispatchGqaSuper32(false))
      // Rebuild envelopes restores freshness -> annihilation active again
      .then(stepRebuildSuper32Envelopes)
      .then(stepDispatchGqaSuper32(false))
      // Reject corrupted CRC, wrong wire version, and replay over TCP without mutating active table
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

  // ---- 8 Red-Team Negative-Control Mutants ([NEG 1..8]) ----

  run neg1OverOccupancyDeadlockCaughtTest = {
    init
      .then(injectUncheckedMutant(65, 44, 16384, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invOccupancySafe) and not(invAll))
  }

  run neg2ChunkedSramOverflowCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 49152, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0))
      .expect(not(invSramBudgetSafe) and not(invAll))
  }

  run neg3UnticketedEpochAbaCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0))
      .expect(not(invEpochMonotonicSafe) and not(invAll))
  }

  run neg4OffSpineMoeDramBlowupCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 100400000, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0))
      .expect(not(invMimoZeroExtraDram) and not(invAll))
  }

  run neg5OversizedGossipFrameCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 300, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0))
      .expect(not(invGossipBounded) and not(invAll))
  }

  run neg6DirectKvSpliceOrDriftCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 228, 1, 1, 0, 0, 0, 0, 0, 1, 0, 0))
      .expect(not(invTraceZeroSpliceZeroDrift) and not(invAll))
  }

  run neg7StaleSuper32BoundsFalseSkipCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0))
      .expect(not(invSuper32EpochFresh) and not(invAll))
  }

  run neg8TcpBadCrcOrPoisonTraceGossipCaughtTest = {
    init
      .then(injectUncheckedMutant(16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
      .expect(not(invTcpTraceWireSafe) and not(invAll))
  }
}
