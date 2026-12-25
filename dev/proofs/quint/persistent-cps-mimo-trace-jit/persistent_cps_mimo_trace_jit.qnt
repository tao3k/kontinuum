// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/PersistentCpsMimoBase.lean`.
// Persistent CPS Chunked F-Streaming, Phase-Split MIMO, Super32, & Trace-JIT State Machine.

module persistent_cps_mimo_trace_jit_base {
  import persistent_cps_mimo_helpers.* from "./persistent_cps_mimo_helpers"

  var hwCores: int
  var hwKRes: int
  var hwMaxRegs: int
  var hwSramBudget: int
  var launchedWgs: int
  var kernelRegs: int
  var reqSramBytes: int
  var hiddenDim: int
  var chunkF: int
  var ticketEpoch: int
  var mimoExtraDramBytes: int
  var mimoPhaseSplit: bool
  var kvWriteEpoch: int
  var kvCompactionEpoch: int
  var kvLen: int
  var super32BoundsEpoch: int
  var super32BoundsCompactionEpoch: int
  var super32IndexedNKv: int
  var super32IncrementalUpdates: int
  var super32FullRebuilds: int
  var super32AnnihilatedWaves: int
  var super32FallbackWaves: int
  var localModelFp: int
  var prefixPos: int
  var cartridgeCount: int
  var cartridgeConfidence: int
  var lastGossipPktBytes: int
  var directKvSpliceCount: int
  var strictDriftCount: int
  var totalVerifiedSteps: int
  var tcpReplayRejectedCount: int
  var meshPeerErrorCount: int
  var swaWrapFallbackCount: int
  var httpReconcileRejectedCount: int
  var specVerifyBypassCount: int
  var specRollbackCount: int
  var peerConsecFailures: int
  var peerBackoffMs: int
  var peerMaxBackoffMs: int
  var antiEntropySelfHeals: int
  var occupancyViolations: int
  var sramOverflowViolations: int
  var epochAbaViolations: int
  var mimoDramBlowupViolations: int
  var gossipAdmissionViolations: int
  var traceDriftOrSpliceViolations: int
  var staleBoundsSkipViolations: int
  var tcpWirePoisonViolations: int
  var incrementalStaleViolations: int
  var meshPoisonAdmittedViolations: int
  var swaWrapViolations: int
  var httpReconcileViolations: int
  var specRollbackViolations: int
  var antiEntropyBackoffViolations: int

  action init = all {
    hwCores' = 16,
    hwKRes' = 2,
    hwMaxRegs' = 56,
    hwSramBudget' = 32768,
    launchedWgs' = 16,
    kernelRegs' = 44,
    reqSramBytes' = 16384,
    hiddenDim' = 2048,
    chunkF' = 2048,
    ticketEpoch' = 1,
    mimoExtraDramBytes' = 0,
    mimoPhaseSplit' = true,
    kvWriteEpoch' = 1,
    kvCompactionEpoch' = 1,
    kvLen' = 128,
    super32BoundsEpoch' = 1,
    super32BoundsCompactionEpoch' = 1,
    super32IndexedNKv' = 128,
    super32IncrementalUpdates' = 0,
    super32FullRebuilds' = 1,
    super32AnnihilatedWaves' = 0,
    super32FallbackWaves' = 0,
    localModelFp' = 777,
    prefixPos' = 128,
    cartridgeCount' = 0,
    cartridgeConfidence' = 0,
    lastGossipPktBytes' = 0,
    directKvSpliceCount' = 0,
    strictDriftCount' = 0,
    totalVerifiedSteps' = 0,
    tcpReplayRejectedCount' = 0,
    meshPeerErrorCount' = 0,
    swaWrapFallbackCount' = 0,
    httpReconcileRejectedCount' = 0,
    specVerifyBypassCount' = 0,
    specRollbackCount' = 0,
    peerConsecFailures' = 0,
    peerBackoffMs' = 0,
    peerMaxBackoffMs' = 8000,
    antiEntropySelfHeals' = 0,
    occupancyViolations' = 0,
    sramOverflowViolations' = 0,
    epochAbaViolations' = 0,
    mimoDramBlowupViolations' = 0,
    gossipAdmissionViolations' = 0,
    traceDriftOrSpliceViolations' = 0,
    staleBoundsSkipViolations' = 0,
    tcpWirePoisonViolations' = 0,
    incrementalStaleViolations' = 0,
    meshPoisonAdmittedViolations' = 0,
    swaWrapViolations' = 0,
    httpReconcileViolations' = 0,
    specRollbackViolations' = 0,
    antiEntropyBackoffViolations' = 0,
  }

  action stepConfigureHardwareEnvelope(cores: int, kRes: int, maxRegs: int, sramBudget: int): bool = all {
    (cores > 0),
    (kRes > 0),
    (maxRegs > 0),
    (sramBudget >= 4096),
    hwCores' = cores,
    hwKRes' = kRes,
    hwMaxRegs' = maxRegs,
    hwSramBudget' = sramBudget,
    launchedWgs' = (if ((launchedWgs <= (cores * kRes))) launchedWgs else (cores * kRes)),
    kernelRegs' = (if ((kernelRegs <= maxRegs)) kernelRegs else maxRegs),
    reqSramBytes' = (if ((reqSramBytes <= sramBudget)) reqSramBytes else 4096),
    hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit, kvWriteEpoch' = kvWriteEpoch,
    kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv, super32IncrementalUpdates' = super32IncrementalUpdates,
    super32FullRebuilds' = super32FullRebuilds, super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, prefixPos' = prefixPos, cartridgeCount' = cartridgeCount,
    cartridgeConfidence' = cartridgeConfidence, lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount,
    meshPeerErrorCount' = meshPeerErrorCount, swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures,
    peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs, antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations,
    mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations, traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations,
    meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations, httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
  }

  action stepScheduleChunkedCpsWave(reqWgs: int, regs: int, h: int, cf: int, prodEpoch: int): bool = {
    val neededSram = sramForChunk(h, cf)
    val occOk = and {
    (reqWgs >= 1),
    (reqWgs <= (hwCores * hwKRes)),
    (regs <= hwMaxRegs)
  }
    val sramOk = and {
    (h > 0),
    (cf > 0),
    (neededSram <= hwSramBudget)
  }
    val epochOk = (prodEpoch >= ticketEpoch)
    val admitted = and {
    occOk,
    sramOk,
    epochOk
  }
    all {
      launchedWgs' = (if (admitted) reqWgs else launchedWgs),
      kernelRegs' = (if (admitted) regs else kernelRegs),
      reqSramBytes' = (if (admitted) neededSram else reqSramBytes),
      hiddenDim' = (if (admitted) h else hiddenDim),
      chunkF' = (if (admitted) cf else chunkF),
      ticketEpoch' = (if (admitted) (prodEpoch + 1) else ticketEpoch),
      hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv,
      super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds, super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, prefixPos' = prefixPos,
      cartridgeCount' = cartridgeCount, cartridgeConfidence' = cartridgeConfidence, lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps,
      tcpReplayRejectedCount' = tcpReplayRejectedCount, meshPeerErrorCount' = meshPeerErrorCount, swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount,
      peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs, antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations, traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations,
      incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations, httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepAdmitMimoDarkSlot(phaseSplit: bool, sharesParent: bool, expertSubset: bool, alienBytes: int): bool = {
    val extraBytes = (if (phaseSplit) 0 else (if ((sharesParent and expertSubset)) 0 else alienBytes))
    val admitted = (extraBytes == 0)
    all {
      mimoExtraDramBytes' = (if (admitted) 0 else mimoExtraDramBytes),
      mimoPhaseSplit' = (if (admitted) phaseSplit else mimoPhaseSplit),
      hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch,
      kvLen' = kvLen, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv, super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds,
      super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, prefixPos' = prefixPos, cartridgeCount' = cartridgeCount, cartridgeConfidence' = cartridgeConfidence,
      lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount, meshPeerErrorCount' = meshPeerErrorCount,
      swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs, antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations, traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapViolations' = swaWrapViolations, httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepAppendKvMonotonic(delta: int): bool = all {
    (delta >= 1),
    kvWriteEpoch' = (kvWriteEpoch + 1),
    kvLen' = (kvLen + delta),
    hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
    reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
    kvCompactionEpoch' = kvCompactionEpoch, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv, super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds,
    super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, prefixPos' = prefixPos, cartridgeCount' = cartridgeCount, cartridgeConfidence' = cartridgeConfidence,
    lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount, meshPeerErrorCount' = meshPeerErrorCount,
    swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs,
    peerMaxBackoffMs' = peerMaxBackoffMs, antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations,
    gossipAdmissionViolations' = gossipAdmissionViolations, traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
    swaWrapViolations' = swaWrapViolations, httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
  }

  action stepAdvanceKvWriteEpoch: bool = all {
    kvWriteEpoch' = (kvWriteEpoch + 1),
    kvLen' = (kvLen + 1),
    hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
    reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
    kvCompactionEpoch' = kvCompactionEpoch, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv, super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds,
    super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, prefixPos' = prefixPos, cartridgeCount' = cartridgeCount, cartridgeConfidence' = cartridgeConfidence,
    lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount, meshPeerErrorCount' = meshPeerErrorCount,
    swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs,
    peerMaxBackoffMs' = peerMaxBackoffMs, antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations,
    gossipAdmissionViolations' = gossipAdmissionViolations, traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
    swaWrapViolations' = swaWrapViolations, httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
  }

  action stepIncrementalUpdateSuper32: bool = {
    val canIncremental = and {
    (super32BoundsCompactionEpoch == kvCompactionEpoch),
    (super32BoundsEpoch >= 1),
    (super32IndexedNKv >= 1),
    (kvLen > super32IndexedNKv)
  }
    all {
      super32BoundsEpoch' = (if (canIncremental) kvWriteEpoch else super32BoundsEpoch),
      super32IndexedNKv' = (if (canIncremental) kvLen else super32IndexedNKv),
      super32IncrementalUpdates' = (if (canIncremental) (super32IncrementalUpdates + 1) else super32IncrementalUpdates),
      hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32FullRebuilds' = super32FullRebuilds, super32AnnihilatedWaves' = super32AnnihilatedWaves,
      super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, prefixPos' = prefixPos, cartridgeCount' = cartridgeCount, cartridgeConfidence' = cartridgeConfidence, lastGossipPktBytes' = lastGossipPktBytes,
      directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount, meshPeerErrorCount' = meshPeerErrorCount, swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepRebuildSuper32Envelopes: bool = all {
    super32BoundsEpoch' = kvWriteEpoch,
    super32BoundsCompactionEpoch' = kvCompactionEpoch,
    super32IndexedNKv' = kvLen,
    super32FullRebuilds' = (super32FullRebuilds + 1),
    hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
    reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
    kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, super32IncrementalUpdates' = super32IncrementalUpdates, super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves,
    localModelFp' = localModelFp, prefixPos' = prefixPos, cartridgeCount' = cartridgeCount, cartridgeConfidence' = cartridgeConfidence, lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount,
    strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount, meshPeerErrorCount' = meshPeerErrorCount, swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount,
    specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs, antiEntropySelfHeals' = antiEntropySelfHeals,
    occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations, traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
    staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations, httpReconcileViolations' = httpReconcileViolations,
    specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
  }

  action stepDispatchGqaSuper32(autoRebuild: bool): bool = {
    val fresh = ((super32BoundsEpoch == kvWriteEpoch) and (super32BoundsCompactionEpoch == kvCompactionEpoch))
    val canIncremental = and {
    autoRebuild,
    not(fresh),
    (super32BoundsCompactionEpoch == kvCompactionEpoch),
    (super32BoundsEpoch >= 1),
    (super32IndexedNKv >= 1),
    (kvLen > super32IndexedNKv)
  }
    val needFull = and {
    autoRebuild,
    not(fresh),
    not(canIncremental)
  }
    val canAnnihilate = (fresh or autoRebuild)
    all {
      super32BoundsEpoch' = (if (autoRebuild) kvWriteEpoch else super32BoundsEpoch),
      super32BoundsCompactionEpoch' = (if (needFull) kvCompactionEpoch else super32BoundsCompactionEpoch),
      super32IndexedNKv' = (if (autoRebuild) kvLen else super32IndexedNKv),
      super32IncrementalUpdates' = (if (canIncremental) (super32IncrementalUpdates + 1) else super32IncrementalUpdates),
      super32FullRebuilds' = (if (needFull) (super32FullRebuilds + 1) else super32FullRebuilds),
      super32AnnihilatedWaves' = (if (canAnnihilate) (super32AnnihilatedWaves + 1) else super32AnnihilatedWaves),
      super32FallbackWaves' = (if (canAnnihilate) super32FallbackWaves else (super32FallbackWaves + 1)),
      hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, localModelFp' = localModelFp, prefixPos' = prefixPos, cartridgeCount' = cartridgeCount,
      cartridgeConfidence' = cartridgeConfidence, lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount,
      meshPeerErrorCount' = meshPeerErrorCount, swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs, antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations, traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations, httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepCompactContext: bool = all {
    kvWriteEpoch' = (kvWriteEpoch + 1),
    kvCompactionEpoch' = (kvCompactionEpoch + 1),
    kvLen' = 64,
    prefixPos' = 0,
    hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
    reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
    super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv, super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds, super32AnnihilatedWaves' = super32AnnihilatedWaves,
    super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, cartridgeCount' = cartridgeCount, cartridgeConfidence' = cartridgeConfidence, lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount,
    strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount, meshPeerErrorCount' = meshPeerErrorCount, swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount,
    specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs, antiEntropySelfHeals' = antiEntropySelfHeals,
    occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations, traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
    staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations, httpReconcileViolations' = httpReconcileViolations,
    specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
  }

  action stepIngestGossipCartridge(pktBytes: int, sealOk: bool, frameFp: int, hitCount: int, minK: int, payloadLen: int): bool = {
    val admitted = and {
    (pktBytes > 0),
    (pktBytes <= 256),
    sealOk,
    (frameFp == localModelFp),
    (hitCount >= minK),
    (payloadLen > 0)
  }
    all {
      cartridgeCount' = (if (admitted) (cartridgeCount + 1) else cartridgeCount),
      cartridgeConfidence' = (if (admitted) hitCount else cartridgeConfidence),
      lastGossipPktBytes' = (if (admitted) pktBytes else lastGossipPktBytes),
      hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv,
      super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds, super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, prefixPos' = prefixPos,
      directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount, meshPeerErrorCount' = meshPeerErrorCount, swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepTcpPeerIngestTraceGossip(wireVer: int, crcOk: bool, isReplay: bool, pktBytes: int, sealOk: bool, frameFp: int, hitCount: int, minK: int, payloadLen: int): bool = {
    val admitted = and {
    (wireVer == 1),
    crcOk,
    not(isReplay),
    (pktBytes > 0),
    (pktBytes <= 256),
    sealOk,
    (frameFp == localModelFp),
    (hitCount >= minK),
    (payloadLen > 0)
  }
    all {
      cartridgeCount' = (if (admitted) (cartridgeCount + 1) else cartridgeCount),
      cartridgeConfidence' = (if (admitted) hitCount else cartridgeConfidence),
      lastGossipPktBytes' = (if (admitted) pktBytes else lastGossipPktBytes),
      tcpReplayRejectedCount' = (if (isReplay) (tcpReplayRejectedCount + 1) else tcpReplayRejectedCount),
      hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv,
      super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds, super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, prefixPos' = prefixPos,
      directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, meshPeerErrorCount' = meshPeerErrorCount, swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount,
      specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs, antiEntropySelfHeals' = antiEntropySelfHeals,
      occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations, traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations, httpReconcileViolations' = httpReconcileViolations,
      specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepReconcileMeshPeer(peerFailed: bool, wireVer: int, crcOk: bool, isReplay: bool, pktBytes: int, sealOk: bool, frameFp: int, hitCount: int, minK: int, payloadLen: int): bool = {
    val admitted = and {
    not(peerFailed),
    (wireVer == 1),
    crcOk,
    not(isReplay),
    (pktBytes > 0),
    (pktBytes <= 256),
    sealOk,
    (frameFp == localModelFp),
    (hitCount >= minK),
    (payloadLen > 0)
  }
    all {
      cartridgeCount' = (if (admitted) (cartridgeCount + 1) else cartridgeCount),
      cartridgeConfidence' = (if (admitted) hitCount else cartridgeConfidence),
      lastGossipPktBytes' = (if (admitted) pktBytes else lastGossipPktBytes),
      tcpReplayRejectedCount' = (if ((not(peerFailed) and isReplay)) (tcpReplayRejectedCount + 1) else tcpReplayRejectedCount),
      meshPeerErrorCount' = (if (peerFailed) (meshPeerErrorCount + 1) else meshPeerErrorCount),
      hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv,
      super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds, super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, prefixPos' = prefixPos,
      directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount,
      specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs, antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations, traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations, httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepSingleWaveVerifyTrace(quotientMode: bool, draftTok: int, targetTok: int): bool = {
    val matched = (if (quotientMode) (canonicalClass(draftTok) == canonicalClass(targetTok)) else (draftTok == targetTok))
    val nextConf = (if (matched) (cartridgeConfidence + 1) else (if ((cartridgeConfidence > 0)) (cartridgeConfidence - 1) else 0))
    all {
      (cartridgeCount > 0),
      prefixPos' = (prefixPos + 1),
      cartridgeConfidence' = nextConf,
      totalVerifiedSteps' = (totalVerifiedSteps + 1),
      hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv,
      super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds, super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, cartridgeCount' = cartridgeCount,
      lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, tcpReplayRejectedCount' = tcpReplayRejectedCount, meshPeerErrorCount' = meshPeerErrorCount, swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepDispatchMultiLayerSuper32(layerIsSwa: bool, layerCap: int, layerSwaWin: int): bool = {
    val linearUnwrapped = and {
    (kvLen >= 1),
    (kvLen <= layerCap),
    (not(layerIsSwa) or (kvLen <= layerSwaWin))
  }
    val fresh = and {
    (super32BoundsEpoch == kvWriteEpoch),
    (super32BoundsCompactionEpoch == kvCompactionEpoch),
    (super32IndexedNKv == kvLen)
  }
    val canAnn = (linearUnwrapped and fresh)
    all {
      super32AnnihilatedWaves' = (if (canAnn) (super32AnnihilatedWaves + 1) else super32AnnihilatedWaves),
      super32FallbackWaves' = (if (canAnn) super32FallbackWaves else (super32FallbackWaves + 1)),
      swaWrapFallbackCount' = (if (not(linearUnwrapped)) (swaWrapFallbackCount + 1) else swaWrapFallbackCount),
      hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv,
      super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds, localModelFp' = localModelFp, prefixPos' = prefixPos, cartridgeCount' = cartridgeCount, cartridgeConfidence' = cartridgeConfidence,
      lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount, meshPeerErrorCount' = meshPeerErrorCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepHttpTraceJitReconcile(tenantDomain: int, tenantQuarantined: bool, peerCount: int, entriesValid: bool, timeoutValid: bool, failedPeers: int, honestNew: int): bool = {
    val forbidden = ((tenantDomain <= 0) or tenantQuarantined)
    val badRequest = or {
    (peerCount <= 0),
    (peerCount > 16),
    not(entriesValid),
    not(timeoutValid)
  }
    val admitted = (not(forbidden) and not(badRequest))
    all {
      (failedPeers >= 0),
      (failedPeers <= peerCount),
      (honestNew >= 0),
      cartridgeCount' = (if (admitted) (cartridgeCount + honestNew) else cartridgeCount),
      meshPeerErrorCount' = (if (admitted) (meshPeerErrorCount + failedPeers) else meshPeerErrorCount),
      httpReconcileRejectedCount' = (if (admitted) httpReconcileRejectedCount else (httpReconcileRejectedCount + 1)),
      hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv,
      super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds, super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, prefixPos' = prefixPos,
      cartridgeConfidence' = cartridgeConfidence, lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount,
      swaWrapFallbackCount' = swaWrapFallbackCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepSpeculativeWaveOrRollback(batch: int, rollback: bool): bool = {
    val canRewrite = and {
    not(rollback),
    (batch == 1),
    (super32BoundsEpoch == kvWriteEpoch),
    (super32BoundsCompactionEpoch == kvCompactionEpoch),
    (super32IndexedNKv == kvLen)
  }
    val nextKvLen = (if ((rollback and (kvLen > 32))) (kvLen - 16) else kvLen)
    all {
      (batch >= 1),
      kvWriteEpoch' = (if (rollback) (kvWriteEpoch + 1) else kvWriteEpoch),
      kvCompactionEpoch' = (if (rollback) (kvCompactionEpoch + 1) else kvCompactionEpoch),
      kvLen' = nextKvLen,
      super32AnnihilatedWaves' = (if (canRewrite) (super32AnnihilatedWaves + 1) else super32AnnihilatedWaves),
      super32FallbackWaves' = (if ((not(rollback) and not(canRewrite))) (super32FallbackWaves + 1) else super32FallbackWaves),
      specVerifyBypassCount' = (if ((not(rollback) and (batch > 1))) (specVerifyBypassCount + 1) else specVerifyBypassCount),
      specRollbackCount' = (if (rollback) (specRollbackCount + 1) else specRollbackCount),
      hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
      super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv, super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds, localModelFp' = localModelFp,
      prefixPos' = prefixPos, cartridgeCount' = cartridgeCount, cartridgeConfidence' = cartridgeConfidence, lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount,
      totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount, meshPeerErrorCount' = meshPeerErrorCount, swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount, peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs, antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations, traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations, httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepAntiEntropyPeerTick(probeHealthy: bool, baseBackoffMs: int, honestNew: int): bool = {
    val nextFails = (if (probeHealthy) 0 else (peerConsecFailures + 1))
    val rawBo = (if (probeHealthy) 0 else (if ((peerConsecFailures == 0)) baseBackoffMs else (peerBackoffMs * 2)))
    val nextBo = (if ((rawBo > peerMaxBackoffMs)) peerMaxBackoffMs else rawBo)
    val healed = (probeHealthy and (peerConsecFailures > 0))
    all {
      (baseBackoffMs >= 10),
      (baseBackoffMs <= peerMaxBackoffMs),
      (honestNew >= 0),
      cartridgeCount' = (if (probeHealthy) (cartridgeCount + honestNew) else cartridgeCount),
      meshPeerErrorCount' = (if (probeHealthy) meshPeerErrorCount else (meshPeerErrorCount + 1)),
      peerConsecFailures' = nextFails,
      peerBackoffMs' = nextBo,
      antiEntropySelfHeals' = (if (healed) (antiEntropySelfHeals + 1) else antiEntropySelfHeals),
      hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, mimoExtraDramBytes' = mimoExtraDramBytes, mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv,
      super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds, super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, prefixPos' = prefixPos,
      cartridgeConfidence' = cartridgeConfidence, lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount,
      swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerMaxBackoffMs' = peerMaxBackoffMs, occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations, gossipAdmissionViolations' = gossipAdmissionViolations, traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations, swaWrapViolations' = swaWrapViolations, httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action baseStep = any {
    {
      nondet cores = oneOf(Set(8, 16, 19, 32, 64))
      stepConfigureHardwareEnvelope(cores, 2, 56, 32768)
    },
    {
      nondet reqWgs = oneOf(Set(1, 16, 32, 38, 129))
      nondet regs = oneOf(Set(44, 52, 68))
      nondet h = oneOf(Set(1024, 2048, 4096))
      nondet cf = oneOf(Set(512, 2048, 8192))
      nondet prodEpoch = oneOf(Set(0, 1, 2, 3))
      stepScheduleChunkedCpsWave(reqWgs, regs, h, cf, prodEpoch)
    },
    {
      nondet phaseSplit = oneOf(Set(true, false))
      nondet sharesParent = oneOf(Set(true, false))
      nondet expertSubset = oneOf(Set(true, false))
      stepAdmitMimoDarkSlot(phaseSplit, sharesParent, expertSubset, 100400000)
    },
    {
      nondet delta = oneOf(Set(1, 4, 32))
      stepAppendKvMonotonic(delta)
    },
    stepIncrementalUpdateSuper32,
    stepRebuildSuper32Envelopes,
    {
      nondet autoRebuild = oneOf(Set(true, false))
      stepDispatchGqaSuper32(autoRebuild)
    },
    stepCompactContext,
    {
      nondet pktBytes = oneOf(Set(128, 228, 300))
      nondet sealOk = oneOf(Set(true, false))
      nondet frameFp = oneOf(Set(777, 999))
      nondet hitCount = oneOf(Set(1, 3))
      stepIngestGossipCartridge(pktBytes, sealOk, frameFp, hitCount, 2, 8)
    },
    {
      nondet wireVer = oneOf(Set(1, 2))
      nondet crcOk = oneOf(Set(true, false))
      nondet isReplay = oneOf(Set(true, false))
      nondet pktBytes = oneOf(Set(128, 228, 300))
      nondet sealOk = oneOf(Set(true, false))
      nondet frameFp = oneOf(Set(777, 999))
      stepTcpPeerIngestTraceGossip(wireVer, crcOk, isReplay, pktBytes, sealOk, frameFp, 3, 2, 8)
    },
    {
      nondet peerFailed = oneOf(Set(true, false))
      nondet crcOk = oneOf(Set(true, false))
      nondet sealOk = oneOf(Set(true, false))
      nondet frameFp = oneOf(Set(777, 999))
      stepReconcileMeshPeer(peerFailed, 1, crcOk, false, 200, sealOk, frameFp, 8, 8, 8)
    },
    {
      nondet quotientMode = oneOf(Set(true, false))
      nondet draftTok = oneOf(Set(10, 11, 14))
      nondet targetTok = oneOf(Set(10, 12))
      stepSingleWaveVerifyTrace(quotientMode, draftTok, targetTok)
    },
    {
      nondet layerIsSwa = oneOf(Set(true, false))
      nondet layerCap = oneOf(Set(128, 512, 4096))
      stepDispatchMultiLayerSuper32(layerIsSwa, layerCap, (if (layerIsSwa) 128 else 0))
    },
    {
      nondet tenantDomain = oneOf(Set(0, 1))
      nondet tenantQuarantined = oneOf(Set(true, false))
      nondet peerCount = oneOf(Set(0, 3, 20))
      nondet entriesValid = oneOf(Set(true, false))
      stepHttpTraceJitReconcile(tenantDomain, tenantQuarantined, peerCount, entriesValid, true, (if ((peerCount >= 1)) 1 else 0), 1)
    },
    {
      nondet batch = oneOf(Set(1, 4))
      nondet rollback = oneOf(Set(true, false))
      stepSpeculativeWaveOrRollback(batch, rollback)
    },
    {
      nondet probeHealthy = oneOf(Set(true, false))
      stepAntiEntropyPeerTick(probeHealthy, 100, 1)
    },
  }

  val invOccupancySafe = and {
    (hwCores > 0),
    (hwKRes > 0),
    (launchedWgs >= 1),
    (launchedWgs <= (hwCores * hwKRes)),
    (kernelRegs <= hwMaxRegs),
    (occupancyViolations == 0)
  }
  val invSramBudgetSafe = ((reqSramBytes <= hwSramBudget) and (sramOverflowViolations == 0))
  val invEpochMonotonicSafe = ((ticketEpoch >= 1) and (epochAbaViolations == 0))
  val invMimoZeroExtraDram = ((mimoExtraDramBytes == 0) and (mimoDramBlowupViolations == 0))
  val invGossipBounded = ((lastGossipPktBytes <= 256) and (gossipAdmissionViolations == 0))
  val invTraceZeroSpliceZeroDrift = and {
    (directKvSpliceCount == 0),
    (strictDriftCount == 0),
    (traceDriftOrSpliceViolations == 0)
  }
  val invSuper32EpochFresh = and {
    (kvWriteEpoch >= 1),
    (super32BoundsEpoch <= kvWriteEpoch),
    (staleBoundsSkipViolations == 0)
  }
  val invTcpTraceWireSafe = (tcpWirePoisonViolations == 0)
  val invSuper32IncrementalSafe = and {
    (kvCompactionEpoch >= 1),
    (super32BoundsCompactionEpoch <= kvCompactionEpoch),
    (incrementalStaleViolations == 0)
  }
  val invMeshReconcileSafe = (meshPoisonAdmittedViolations == 0)
  val invSwaWrapSafe = (swaWrapViolations == 0)
  val invHttpReconcileSafe = (httpReconcileViolations == 0)
  val invSpecRollbackSafe = (specRollbackViolations == 0)
  val invAntiEntropyBackoffSafe = and {
    (peerBackoffMs >= 0),
    (peerBackoffMs <= peerMaxBackoffMs),
    (antiEntropyBackoffViolations == 0)
  }

  val invAll = all {
    invOccupancySafe,
    invSramBudgetSafe,
    invEpochMonotonicSafe,
    invMimoZeroExtraDram,
    invGossipBounded,
    invTraceZeroSpliceZeroDrift,
    invSuper32EpochFresh,
    invTcpTraceWireSafe,
    invSuper32IncrementalSafe,
    invMeshReconcileSafe,
    invSwaWrapSafe,
    invHttpReconcileSafe,
    invSpecRollbackSafe,
    invAntiEntropyBackoffSafe,
  }
}

module persistent_cps_mimo_trace_jit {
  import persistent_cps_mimo_trace_jit_base.*
  export persistent_cps_mimo_trace_jit_base.*

  action step = baseStep
}

module neg_mimo_admits_alien_dram {
  import persistent_cps_mimo_helpers.* from "./persistent_cps_mimo_helpers"
  import persistent_cps_mimo_trace_jit_base.*

  action stepAdmitMimoDarkSlot__mut(phaseSplit: bool, sharesParent: bool, expertSubset: bool, alienBytes: int): bool = {
    val extraBytes = (if (phaseSplit) 0 else (if ((sharesParent and expertSubset)) 0 else alienBytes))
    val admitted = (extraBytes == 0)
    all {
      mimoExtraDramBytes' = extraBytes,
      mimoPhaseSplit' = (if (admitted) phaseSplit else mimoPhaseSplit),
      hwCores' = hwCores, hwKRes' = hwKRes, hwMaxRegs' = hwMaxRegs, hwSramBudget' = hwSramBudget, launchedWgs' = launchedWgs, kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes, hiddenDim' = hiddenDim, chunkF' = chunkF, ticketEpoch' = ticketEpoch, kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch,
      kvLen' = kvLen, super32BoundsEpoch' = super32BoundsEpoch, super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch, super32IndexedNKv' = super32IndexedNKv, super32IncrementalUpdates' = super32IncrementalUpdates, super32FullRebuilds' = super32FullRebuilds,
      super32AnnihilatedWaves' = super32AnnihilatedWaves, super32FallbackWaves' = super32FallbackWaves, localModelFp' = localModelFp, prefixPos' = prefixPos, cartridgeCount' = cartridgeCount, cartridgeConfidence' = cartridgeConfidence,
      lastGossipPktBytes' = lastGossipPktBytes, directKvSpliceCount' = directKvSpliceCount, strictDriftCount' = strictDriftCount, totalVerifiedSteps' = totalVerifiedSteps, tcpReplayRejectedCount' = tcpReplayRejectedCount, meshPeerErrorCount' = meshPeerErrorCount,
      swaWrapFallbackCount' = swaWrapFallbackCount, httpReconcileRejectedCount' = httpReconcileRejectedCount, specVerifyBypassCount' = specVerifyBypassCount, specRollbackCount' = specRollbackCount, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs, antiEntropySelfHeals' = antiEntropySelfHeals, occupancyViolations' = occupancyViolations, sramOverflowViolations' = sramOverflowViolations, epochAbaViolations' = epochAbaViolations, mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations, traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations, staleBoundsSkipViolations' = staleBoundsSkipViolations, tcpWirePoisonViolations' = tcpWirePoisonViolations, incrementalStaleViolations' = incrementalStaleViolations, meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapViolations' = swaWrapViolations, httpReconcileViolations' = httpReconcileViolations, specRollbackViolations' = specRollbackViolations, antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action step = any {
    {
      nondet cores = oneOf(Set(8, 16, 19, 32, 64))
      stepConfigureHardwareEnvelope(cores, 2, 56, 32768)
    },
    {
      nondet reqWgs = oneOf(Set(1, 16, 32, 38, 129))
      nondet regs = oneOf(Set(44, 52, 68))
      nondet h = oneOf(Set(1024, 2048, 4096))
      nondet cf = oneOf(Set(512, 2048, 8192))
      nondet prodEpoch = oneOf(Set(0, 1, 2, 3))
      stepScheduleChunkedCpsWave(reqWgs, regs, h, cf, prodEpoch)
    },
    {
      nondet phaseSplit = oneOf(Set(true, false))
      nondet sharesParent = oneOf(Set(true, false))
      nondet expertSubset = oneOf(Set(true, false))
      stepAdmitMimoDarkSlot__mut(phaseSplit, sharesParent, expertSubset, 100400000)
    },
    {
      nondet delta = oneOf(Set(1, 4, 32))
      stepAppendKvMonotonic(delta)
    },
    stepIncrementalUpdateSuper32,
    stepRebuildSuper32Envelopes,
    {
      nondet autoRebuild = oneOf(Set(true, false))
      stepDispatchGqaSuper32(autoRebuild)
    },
    stepCompactContext,
    {
      nondet pktBytes = oneOf(Set(128, 228, 300))
      nondet sealOk = oneOf(Set(true, false))
      nondet frameFp = oneOf(Set(777, 999))
      nondet hitCount = oneOf(Set(1, 3))
      stepIngestGossipCartridge(pktBytes, sealOk, frameFp, hitCount, 2, 8)
    },
    {
      nondet wireVer = oneOf(Set(1, 2))
      nondet crcOk = oneOf(Set(true, false))
      nondet isReplay = oneOf(Set(true, false))
      nondet pktBytes = oneOf(Set(128, 228, 300))
      nondet sealOk = oneOf(Set(true, false))
      nondet frameFp = oneOf(Set(777, 999))
      stepTcpPeerIngestTraceGossip(wireVer, crcOk, isReplay, pktBytes, sealOk, frameFp, 3, 2, 8)
    },
    {
      nondet peerFailed = oneOf(Set(true, false))
      nondet crcOk = oneOf(Set(true, false))
      nondet sealOk = oneOf(Set(true, false))
      nondet frameFp = oneOf(Set(777, 999))
      stepReconcileMeshPeer(peerFailed, 1, crcOk, false, 200, sealOk, frameFp, 8, 8, 8)
    },
    {
      nondet quotientMode = oneOf(Set(true, false))
      nondet draftTok = oneOf(Set(10, 11, 14))
      nondet targetTok = oneOf(Set(10, 12))
      stepSingleWaveVerifyTrace(quotientMode, draftTok, targetTok)
    },
    {
      nondet layerIsSwa = oneOf(Set(true, false))
      nondet layerCap = oneOf(Set(128, 512, 4096))
      stepDispatchMultiLayerSuper32(layerIsSwa, layerCap, (if (layerIsSwa) 128 else 0))
    },
    {
      nondet tenantDomain = oneOf(Set(0, 1))
      nondet tenantQuarantined = oneOf(Set(true, false))
      nondet peerCount = oneOf(Set(0, 3, 20))
      nondet entriesValid = oneOf(Set(true, false))
      stepHttpTraceJitReconcile(tenantDomain, tenantQuarantined, peerCount, entriesValid, true, (if ((peerCount >= 1)) 1 else 0), 1)
    },
    {
      nondet batch = oneOf(Set(1, 4))
      nondet rollback = oneOf(Set(true, false))
      stepSpeculativeWaveOrRollback(batch, rollback)
    },
    {
      nondet probeHealthy = oneOf(Set(true, false))
      stepAntiEntropyPeerTick(probeHealthy, 100, 1)
    },
  }
}
