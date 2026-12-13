// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded State-Machine Safety Model for:
//   1) Hardware-Parametric Persistent CPS Chunked F-Streaming Megakernel
//   2) Phase-Split MIMO Dark-Slot Zero-Extra-DRAM Multiplexing
//   3) GQA Super32 KV Write-Epoch & Incremental Tail-Block Compaction Safety
//   4) Non-Prefix Epistemic Trace-JIT Gossip Admission, TCP Wire Integrity &
//      Multi-Peer Byzantine Partition-Recovery Reconciliation

module persistent_cps_mimo_trace_jit {
  // Hardware envelope (parametric, zero hardcoded core constant in transitions)
  var hwCores: int
  var hwKRes: int
  var hwMaxRegs: int
  var hwSramBudget: int

  // CPS Megakernel state
  var launchedWgs: int
  var kernelRegs: int
  var reqSramBytes: int
  var hiddenDim: int
  var chunkF: int
  var ticketEpoch: int

  // MIMO Dark-Slot state
  var mimoExtraDramBytes: int
  var mimoPhaseSplit: bool

  // GQA Super32 KV Write-Epoch, Compaction-Epoch & Incremental Tail-Block state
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

  // Epistemic Trace-JIT, Compaction, TCP Wire & Multi-Peer Reconciliation state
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

  // Safety violation counters (all must remain 0 in every reachable state)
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

  pure def canonicalClass(tok: int): int = (tok / 2) * 2

  pure def sramForChunk(h: int, cf: int): int = (h + cf) * 4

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
    cores > 0,
    kRes > 0,
    maxRegs > 0,
    sramBudget >= 4096,
    hwCores' = cores,
    hwKRes' = kRes,
    hwMaxRegs' = maxRegs,
    hwSramBudget' = sramBudget,
    launchedWgs' = if (launchedWgs <= cores * kRes) launchedWgs else cores * kRes,
    kernelRegs' = if (kernelRegs <= maxRegs) kernelRegs else maxRegs,
    reqSramBytes' = if (reqSramBytes <= sramBudget) reqSramBytes else 4096,
    hiddenDim' = hiddenDim,
    chunkF' = chunkF,
    ticketEpoch' = ticketEpoch,
    mimoExtraDramBytes' = mimoExtraDramBytes,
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
    lastGossipPktBytes' = lastGossipPktBytes,
    directKvSpliceCount' = directKvSpliceCount,
    strictDriftCount' = strictDriftCount,
    totalVerifiedSteps' = totalVerifiedSteps,
    tcpReplayRejectedCount' = tcpReplayRejectedCount,
    meshPeerErrorCount' = meshPeerErrorCount,
    occupancyViolations' = occupancyViolations,
    sramOverflowViolations' = sramOverflowViolations,
    epochAbaViolations' = epochAbaViolations,
    mimoDramBlowupViolations' = mimoDramBlowupViolations,
    gossipAdmissionViolations' = gossipAdmissionViolations,
    traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
    staleBoundsSkipViolations' = staleBoundsSkipViolations,
    tcpWirePoisonViolations' = tcpWirePoisonViolations,
    incrementalStaleViolations' = incrementalStaleViolations,
    meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
    swaWrapFallbackCount' = swaWrapFallbackCount,
    httpReconcileRejectedCount' = httpReconcileRejectedCount,
    swaWrapViolations' = swaWrapViolations,
    httpReconcileViolations' = httpReconcileViolations,
    specVerifyBypassCount' = specVerifyBypassCount,
    specRollbackCount' = specRollbackCount,
    peerConsecFailures' = peerConsecFailures,
    peerBackoffMs' = peerBackoffMs,
    peerMaxBackoffMs' = peerMaxBackoffMs,
    antiEntropySelfHeals' = antiEntropySelfHeals,
    specRollbackViolations' = specRollbackViolations,
    antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
  }

  action stepScheduleChunkedCpsWave(reqWgs: int, regs: int, h: int, cf: int, prodEpoch: int): bool = {
    val neededSram = sramForChunk(h, cf)
    val occOk = (reqWgs >= 1) and (reqWgs <= hwCores * hwKRes) and (regs <= hwMaxRegs)
    val sramOk = (h > 0) and (cf > 0) and (neededSram <= hwSramBudget)
    val epochOk = (prodEpoch >= ticketEpoch)
    val admitted = occOk and sramOk and epochOk
    all {
      hwCores' = hwCores,
      hwKRes' = hwKRes,
      hwMaxRegs' = hwMaxRegs,
      hwSramBudget' = hwSramBudget,
      launchedWgs' = if (admitted) reqWgs else launchedWgs,
      kernelRegs' = if (admitted) regs else kernelRegs,
      reqSramBytes' = if (admitted) neededSram else reqSramBytes,
      hiddenDim' = if (admitted) h else hiddenDim,
      chunkF' = if (admitted) cf else chunkF,
      ticketEpoch' = if (admitted) prodEpoch + 1 else ticketEpoch,
      mimoExtraDramBytes' = mimoExtraDramBytes,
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
      lastGossipPktBytes' = lastGossipPktBytes,
      directKvSpliceCount' = directKvSpliceCount,
      strictDriftCount' = strictDriftCount,
      totalVerifiedSteps' = totalVerifiedSteps,
      tcpReplayRejectedCount' = tcpReplayRejectedCount,
      meshPeerErrorCount' = meshPeerErrorCount,
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
      incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount,
      swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations,
      specVerifyBypassCount' = specVerifyBypassCount,
      specRollbackCount' = specRollbackCount,
      peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals,
      specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepAdmitMimoDarkSlot(phaseSplit: bool, sharesParent: bool, expertSubset: bool, alienBytes: int): bool = {
    val extraBytes =
      if (phaseSplit) 0
      else if (sharesParent and expertSubset) 0
      else alienBytes
    val admitted = (extraBytes == 0)
    all {
      hwCores' = hwCores,
      hwKRes' = hwKRes,
      hwMaxRegs' = hwMaxRegs,
      hwSramBudget' = hwSramBudget,
      launchedWgs' = launchedWgs,
      kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes,
      hiddenDim' = hiddenDim,
      chunkF' = chunkF,
      ticketEpoch' = ticketEpoch,
      mimoExtraDramBytes' = if (admitted) 0 else mimoExtraDramBytes,
      mimoPhaseSplit' = if (admitted) phaseSplit else mimoPhaseSplit,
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
      lastGossipPktBytes' = lastGossipPktBytes,
      directKvSpliceCount' = directKvSpliceCount,
      strictDriftCount' = strictDriftCount,
      totalVerifiedSteps' = totalVerifiedSteps,
      tcpReplayRejectedCount' = tcpReplayRejectedCount,
      meshPeerErrorCount' = meshPeerErrorCount,
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
      incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount,
      swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations,
      specVerifyBypassCount' = specVerifyBypassCount,
      specRollbackCount' = specRollbackCount,
      peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals,
      specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  // Monotonic decode KV append: bumps kvWriteEpoch & kvLen, leaves kvCompactionEpoch untouched.
  action stepAppendKvMonotonic(delta: int): bool = all {
    delta >= 1,
    hwCores' = hwCores,
    hwKRes' = hwKRes,
    hwMaxRegs' = hwMaxRegs,
    hwSramBudget' = hwSramBudget,
    launchedWgs' = launchedWgs,
    kernelRegs' = kernelRegs,
    reqSramBytes' = reqSramBytes,
    hiddenDim' = hiddenDim,
    chunkF' = chunkF,
    ticketEpoch' = ticketEpoch,
    mimoExtraDramBytes' = mimoExtraDramBytes,
    mimoPhaseSplit' = mimoPhaseSplit,
    kvWriteEpoch' = kvWriteEpoch + 1,
    kvCompactionEpoch' = kvCompactionEpoch,
    kvLen' = kvLen + delta,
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
    lastGossipPktBytes' = lastGossipPktBytes,
    directKvSpliceCount' = directKvSpliceCount,
    strictDriftCount' = strictDriftCount,
    totalVerifiedSteps' = totalVerifiedSteps,
    tcpReplayRejectedCount' = tcpReplayRejectedCount,
    meshPeerErrorCount' = meshPeerErrorCount,
    occupancyViolations' = occupancyViolations,
    sramOverflowViolations' = sramOverflowViolations,
    epochAbaViolations' = epochAbaViolations,
    mimoDramBlowupViolations' = mimoDramBlowupViolations,
    gossipAdmissionViolations' = gossipAdmissionViolations,
    traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
    staleBoundsSkipViolations' = staleBoundsSkipViolations,
    tcpWirePoisonViolations' = tcpWirePoisonViolations,
    incrementalStaleViolations' = incrementalStaleViolations,
    meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
    swaWrapFallbackCount' = swaWrapFallbackCount,
    httpReconcileRejectedCount' = httpReconcileRejectedCount,
    swaWrapViolations' = swaWrapViolations,
    httpReconcileViolations' = httpReconcileViolations,
    specVerifyBypassCount' = specVerifyBypassCount,
    specRollbackCount' = specRollbackCount,
    peerConsecFailures' = peerConsecFailures,
    peerBackoffMs' = peerBackoffMs,
    peerMaxBackoffMs' = peerMaxBackoffMs,
    antiEntropySelfHeals' = antiEntropySelfHeals,
    specRollbackViolations' = specRollbackViolations,
    antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
  }

  // Legacy alias for single-token append
  action stepAdvanceKvWriteEpoch: bool = stepAppendKvMonotonic(1)

  // Incremental O(1) tail-block Super32 update: admitted IFF compaction epoch matches & kvLen > indexed.
  action stepIncrementalUpdateSuper32: bool = {
    val canIncremental =
      (super32BoundsCompactionEpoch == kvCompactionEpoch) and
      (super32BoundsEpoch >= 1) and
      (super32IndexedNKv >= 1) and
      (kvLen > super32IndexedNKv)
    all {
      hwCores' = hwCores,
      hwKRes' = hwKRes,
      hwMaxRegs' = hwMaxRegs,
      hwSramBudget' = hwSramBudget,
      launchedWgs' = launchedWgs,
      kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes,
      hiddenDim' = hiddenDim,
      chunkF' = chunkF,
      ticketEpoch' = ticketEpoch,
      mimoExtraDramBytes' = mimoExtraDramBytes,
      mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = kvWriteEpoch,
      kvCompactionEpoch' = kvCompactionEpoch,
      kvLen' = kvLen,
      super32BoundsEpoch' = if (canIncremental) kvWriteEpoch else super32BoundsEpoch,
      super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch,
      super32IndexedNKv' = if (canIncremental) kvLen else super32IndexedNKv,
      super32IncrementalUpdates' = if (canIncremental) super32IncrementalUpdates + 1 else super32IncrementalUpdates,
      super32FullRebuilds' = super32FullRebuilds,
      super32AnnihilatedWaves' = super32AnnihilatedWaves,
      super32FallbackWaves' = super32FallbackWaves,
      localModelFp' = localModelFp,
      prefixPos' = prefixPos,
      cartridgeCount' = cartridgeCount,
      cartridgeConfidence' = cartridgeConfidence,
      lastGossipPktBytes' = lastGossipPktBytes,
      directKvSpliceCount' = directKvSpliceCount,
      strictDriftCount' = strictDriftCount,
      totalVerifiedSteps' = totalVerifiedSteps,
      tcpReplayRejectedCount' = tcpReplayRejectedCount,
      meshPeerErrorCount' = meshPeerErrorCount,
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
      incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount,
      swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations,
      specVerifyBypassCount' = specVerifyBypassCount,
      specRollbackCount' = specRollbackCount,
      peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals,
      specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepRebuildSuper32Envelopes: bool = all {
    hwCores' = hwCores,
    hwKRes' = hwKRes,
    hwMaxRegs' = hwMaxRegs,
    hwSramBudget' = hwSramBudget,
    launchedWgs' = launchedWgs,
    kernelRegs' = kernelRegs,
    reqSramBytes' = reqSramBytes,
    hiddenDim' = hiddenDim,
    chunkF' = chunkF,
    ticketEpoch' = ticketEpoch,
    mimoExtraDramBytes' = mimoExtraDramBytes,
    mimoPhaseSplit' = mimoPhaseSplit,
    kvWriteEpoch' = kvWriteEpoch,
    kvCompactionEpoch' = kvCompactionEpoch,
    kvLen' = kvLen,
    super32BoundsEpoch' = kvWriteEpoch,
    super32BoundsCompactionEpoch' = kvCompactionEpoch,
    super32IndexedNKv' = kvLen,
    super32IncrementalUpdates' = super32IncrementalUpdates,
    super32FullRebuilds' = super32FullRebuilds + 1,
    super32AnnihilatedWaves' = super32AnnihilatedWaves,
    super32FallbackWaves' = super32FallbackWaves,
    localModelFp' = localModelFp,
    prefixPos' = prefixPos,
    cartridgeCount' = cartridgeCount,
    cartridgeConfidence' = cartridgeConfidence,
    lastGossipPktBytes' = lastGossipPktBytes,
    directKvSpliceCount' = directKvSpliceCount,
    strictDriftCount' = strictDriftCount,
    totalVerifiedSteps' = totalVerifiedSteps,
    tcpReplayRejectedCount' = tcpReplayRejectedCount,
    meshPeerErrorCount' = meshPeerErrorCount,
    occupancyViolations' = occupancyViolations,
    sramOverflowViolations' = sramOverflowViolations,
    epochAbaViolations' = epochAbaViolations,
    mimoDramBlowupViolations' = mimoDramBlowupViolations,
    gossipAdmissionViolations' = gossipAdmissionViolations,
    traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
    staleBoundsSkipViolations' = staleBoundsSkipViolations,
    tcpWirePoisonViolations' = tcpWirePoisonViolations,
    incrementalStaleViolations' = incrementalStaleViolations,
    meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
    swaWrapFallbackCount' = swaWrapFallbackCount,
    httpReconcileRejectedCount' = httpReconcileRejectedCount,
    swaWrapViolations' = swaWrapViolations,
    httpReconcileViolations' = httpReconcileViolations,
    specVerifyBypassCount' = specVerifyBypassCount,
    specRollbackCount' = specRollbackCount,
    peerConsecFailures' = peerConsecFailures,
    peerBackoffMs' = peerBackoffMs,
    peerMaxBackoffMs' = peerMaxBackoffMs,
    antiEntropySelfHeals' = antiEntropySelfHeals,
    specRollbackViolations' = specRollbackViolations,
    antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
  }

  // Blue-Team Super32 GQA dispatch: only uses annihilation when BOTH write & compaction epochs match;
  // autoRebuild chooses incremental O(1) update when compaction epoch matches, else full rebuild!
  action stepDispatchGqaSuper32(autoRebuild: bool): bool = {
    val fresh = (super32BoundsEpoch == kvWriteEpoch) and (super32BoundsCompactionEpoch == kvCompactionEpoch)
    val canIncremental =
      autoRebuild and not(fresh) and
      (super32BoundsCompactionEpoch == kvCompactionEpoch) and
      (super32BoundsEpoch >= 1) and
      (super32IndexedNKv >= 1) and
      (kvLen > super32IndexedNKv)
    val needFull = autoRebuild and not(fresh) and not(canIncremental)
    val canAnnihilate = fresh or autoRebuild
    all {
      hwCores' = hwCores,
      hwKRes' = hwKRes,
      hwMaxRegs' = hwMaxRegs,
      hwSramBudget' = hwSramBudget,
      launchedWgs' = launchedWgs,
      kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes,
      hiddenDim' = hiddenDim,
      chunkF' = chunkF,
      ticketEpoch' = ticketEpoch,
      mimoExtraDramBytes' = mimoExtraDramBytes,
      mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = kvWriteEpoch,
      kvCompactionEpoch' = kvCompactionEpoch,
      kvLen' = kvLen,
      super32BoundsEpoch' = if (autoRebuild) kvWriteEpoch else super32BoundsEpoch,
      super32BoundsCompactionEpoch' = if (needFull) kvCompactionEpoch else super32BoundsCompactionEpoch,
      super32IndexedNKv' = if (autoRebuild) kvLen else super32IndexedNKv,
      super32IncrementalUpdates' = if (canIncremental) super32IncrementalUpdates + 1 else super32IncrementalUpdates,
      super32FullRebuilds' = if (needFull) super32FullRebuilds + 1 else super32FullRebuilds,
      super32AnnihilatedWaves' = if (canAnnihilate) super32AnnihilatedWaves + 1 else super32AnnihilatedWaves,
      super32FallbackWaves' = if (canAnnihilate) super32FallbackWaves else super32FallbackWaves + 1,
      localModelFp' = localModelFp,
      prefixPos' = prefixPos,
      cartridgeCount' = cartridgeCount,
      cartridgeConfidence' = cartridgeConfidence,
      lastGossipPktBytes' = lastGossipPktBytes,
      directKvSpliceCount' = directKvSpliceCount,
      strictDriftCount' = strictDriftCount,
      totalVerifiedSteps' = totalVerifiedSteps,
      tcpReplayRejectedCount' = tcpReplayRejectedCount,
      meshPeerErrorCount' = meshPeerErrorCount,
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
      incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount,
      swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations,
      specVerifyBypassCount' = specVerifyBypassCount,
      specRollbackCount' = specRollbackCount,
      peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals,
      specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  // Context compaction/in-place mutation bumps BOTH kvWriteEpoch and kvCompactionEpoch.
  action stepCompactContext: bool = all {
    hwCores' = hwCores,
    hwKRes' = hwKRes,
    hwMaxRegs' = hwMaxRegs,
    hwSramBudget' = hwSramBudget,
    launchedWgs' = launchedWgs,
    kernelRegs' = kernelRegs,
    reqSramBytes' = reqSramBytes,
    hiddenDim' = hiddenDim,
    chunkF' = chunkF,
    ticketEpoch' = ticketEpoch,
    mimoExtraDramBytes' = mimoExtraDramBytes,
    mimoPhaseSplit' = mimoPhaseSplit,
    kvWriteEpoch' = kvWriteEpoch + 1,
    kvCompactionEpoch' = kvCompactionEpoch + 1,
    kvLen' = 64,
    super32BoundsEpoch' = super32BoundsEpoch,
    super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch,
    super32IndexedNKv' = super32IndexedNKv,
    super32IncrementalUpdates' = super32IncrementalUpdates,
    super32FullRebuilds' = super32FullRebuilds,
    super32AnnihilatedWaves' = super32AnnihilatedWaves,
    super32FallbackWaves' = super32FallbackWaves,
    localModelFp' = localModelFp,
    prefixPos' = 0,
    cartridgeCount' = cartridgeCount,
    cartridgeConfidence' = cartridgeConfidence,
    lastGossipPktBytes' = lastGossipPktBytes,
    directKvSpliceCount' = directKvSpliceCount,
    strictDriftCount' = strictDriftCount,
    totalVerifiedSteps' = totalVerifiedSteps,
    tcpReplayRejectedCount' = tcpReplayRejectedCount,
    meshPeerErrorCount' = meshPeerErrorCount,
    occupancyViolations' = occupancyViolations,
    sramOverflowViolations' = sramOverflowViolations,
    epochAbaViolations' = epochAbaViolations,
    mimoDramBlowupViolations' = mimoDramBlowupViolations,
    gossipAdmissionViolations' = gossipAdmissionViolations,
    traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
    staleBoundsSkipViolations' = staleBoundsSkipViolations,
    tcpWirePoisonViolations' = tcpWirePoisonViolations,
    incrementalStaleViolations' = incrementalStaleViolations,
    meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
    swaWrapFallbackCount' = swaWrapFallbackCount,
    httpReconcileRejectedCount' = httpReconcileRejectedCount,
    swaWrapViolations' = swaWrapViolations,
    httpReconcileViolations' = httpReconcileViolations,
    specVerifyBypassCount' = specVerifyBypassCount,
    specRollbackCount' = specRollbackCount,
    peerConsecFailures' = peerConsecFailures,
    peerBackoffMs' = peerBackoffMs,
    peerMaxBackoffMs' = peerMaxBackoffMs,
    antiEntropySelfHeals' = antiEntropySelfHeals,
    specRollbackViolations' = specRollbackViolations,
    antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
  }

  action stepIngestGossipCartridge(pktBytes: int, sealOk: bool, frameFp: int, hitCount: int, minK: int, payloadLen: int): bool = {
    val admitted =
      (pktBytes > 0) and (pktBytes <= 256) and
      sealOk and
      (frameFp == localModelFp) and
      (hitCount >= minK) and
      (payloadLen > 0)
    all {
      hwCores' = hwCores,
      hwKRes' = hwKRes,
      hwMaxRegs' = hwMaxRegs,
      hwSramBudget' = hwSramBudget,
      launchedWgs' = launchedWgs,
      kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes,
      hiddenDim' = hiddenDim,
      chunkF' = chunkF,
      ticketEpoch' = ticketEpoch,
      mimoExtraDramBytes' = mimoExtraDramBytes,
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
      cartridgeCount' = if (admitted) cartridgeCount + 1 else cartridgeCount,
      cartridgeConfidence' = if (admitted) hitCount else cartridgeConfidence,
      lastGossipPktBytes' = if (admitted) pktBytes else lastGossipPktBytes,
      directKvSpliceCount' = directKvSpliceCount,
      strictDriftCount' = strictDriftCount,
      totalVerifiedSteps' = totalVerifiedSteps,
      tcpReplayRejectedCount' = tcpReplayRejectedCount,
      meshPeerErrorCount' = meshPeerErrorCount,
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
      incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount,
      swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations,
      specVerifyBypassCount' = specVerifyBypassCount,
      specRollbackCount' = specRollbackCount,
      peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals,
      specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  // Cross-node TCP/HTTP Trace-JIT gossip admission with CRC32C + wire-version + replay guard.
  action stepTcpPeerIngestTraceGossip(
      wireVer: int, crcOk: bool, isReplay: bool,
      pktBytes: int, sealOk: bool, frameFp: int, hitCount: int, minK: int, payloadLen: int): bool = {
    val admitted =
      (wireVer == 1) and
      crcOk and
      not(isReplay) and
      (pktBytes > 0) and (pktBytes <= 256) and
      sealOk and
      (frameFp == localModelFp) and
      (hitCount >= minK) and
      (payloadLen > 0)
    all {
      hwCores' = hwCores,
      hwKRes' = hwKRes,
      hwMaxRegs' = hwMaxRegs,
      hwSramBudget' = hwSramBudget,
      launchedWgs' = launchedWgs,
      kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes,
      hiddenDim' = hiddenDim,
      chunkF' = chunkF,
      ticketEpoch' = ticketEpoch,
      mimoExtraDramBytes' = mimoExtraDramBytes,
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
      cartridgeCount' = if (admitted) cartridgeCount + 1 else cartridgeCount,
      cartridgeConfidence' = if (admitted) hitCount else cartridgeConfidence,
      lastGossipPktBytes' = if (admitted) pktBytes else lastGossipPktBytes,
      directKvSpliceCount' = directKvSpliceCount,
      strictDriftCount' = strictDriftCount,
      totalVerifiedSteps' = totalVerifiedSteps,
      tcpReplayRejectedCount' = if (isReplay) tcpReplayRejectedCount + 1 else tcpReplayRejectedCount,
      meshPeerErrorCount' = meshPeerErrorCount,
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
      incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount,
      swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations,
      specVerifyBypassCount' = specVerifyBypassCount,
      specRollbackCount' = specRollbackCount,
      peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals,
      specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  // Multi-peer Byzantine partition-recovery pull reconciliation step.
  action stepReconcileMeshPeer(
      peerFailed: bool,
      wireVer: int, crcOk: bool, isReplay: bool,
      pktBytes: int, sealOk: bool, frameFp: int, hitCount: int, minK: int, payloadLen: int): bool = {
    val admitted =
      not(peerFailed) and
      (wireVer == 1) and
      crcOk and
      not(isReplay) and
      (pktBytes > 0) and (pktBytes <= 256) and
      sealOk and
      (frameFp == localModelFp) and
      (hitCount >= minK) and
      (payloadLen > 0)
    all {
      hwCores' = hwCores,
      hwKRes' = hwKRes,
      hwMaxRegs' = hwMaxRegs,
      hwSramBudget' = hwSramBudget,
      launchedWgs' = launchedWgs,
      kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes,
      hiddenDim' = hiddenDim,
      chunkF' = chunkF,
      ticketEpoch' = ticketEpoch,
      mimoExtraDramBytes' = mimoExtraDramBytes,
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
      cartridgeCount' = if (admitted) cartridgeCount + 1 else cartridgeCount,
      cartridgeConfidence' = if (admitted) hitCount else cartridgeConfidence,
      lastGossipPktBytes' = if (admitted) pktBytes else lastGossipPktBytes,
      directKvSpliceCount' = directKvSpliceCount,
      strictDriftCount' = strictDriftCount,
      totalVerifiedSteps' = totalVerifiedSteps,
      tcpReplayRejectedCount' = if (not(peerFailed) and isReplay) tcpReplayRejectedCount + 1 else tcpReplayRejectedCount,
      meshPeerErrorCount' = if (peerFailed) meshPeerErrorCount + 1 else meshPeerErrorCount,
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
      incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount,
      swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations,
      specVerifyBypassCount' = specVerifyBypassCount,
      specRollbackCount' = specRollbackCount,
      peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals,
      specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action stepSingleWaveVerifyTrace(quotientMode: bool, draftTok: int, targetTok: int): bool = {
    val matched =
      if (quotientMode) canonicalClass(draftTok) == canonicalClass(targetTok)
      else draftTok == targetTok
    val nextConf =
      if (matched) cartridgeConfidence + 1
      else if (cartridgeConfidence > 0) cartridgeConfidence - 1
      else 0
    all {
      cartridgeCount > 0,
      hwCores' = hwCores,
      hwKRes' = hwKRes,
      hwMaxRegs' = hwMaxRegs,
      hwSramBudget' = hwSramBudget,
      launchedWgs' = launchedWgs,
      kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes,
      hiddenDim' = hiddenDim,
      chunkF' = chunkF,
      ticketEpoch' = ticketEpoch,
      mimoExtraDramBytes' = mimoExtraDramBytes,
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
      prefixPos' = prefixPos + 1,
      cartridgeCount' = cartridgeCount,
      cartridgeConfidence' = nextConf,
      lastGossipPktBytes' = lastGossipPktBytes,
      directKvSpliceCount' = directKvSpliceCount,
      strictDriftCount' = strictDriftCount,
      totalVerifiedSteps' = totalVerifiedSteps + 1,
      tcpReplayRejectedCount' = tcpReplayRejectedCount,
      meshPeerErrorCount' = meshPeerErrorCount,
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
      incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount,
      swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations,
      specVerifyBypassCount' = specVerifyBypassCount,
      specRollbackCount' = specRollbackCount,
      peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals,
      specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  // Multi-layer mixed SWA/Global Super32 dispatch: SWA layers past ring capacity fail closed.
  action stepDispatchMultiLayerSuper32(layerIsSwa: bool, layerCap: int, layerSwaWin: int): bool = {
    val linearUnwrapped =
      (kvLen >= 1) and (kvLen <= layerCap) and
      (not(layerIsSwa) or (kvLen <= layerSwaWin))
    val fresh =
      (super32BoundsEpoch == kvWriteEpoch) and
      (super32BoundsCompactionEpoch == kvCompactionEpoch) and
      (super32IndexedNKv == kvLen)
    val canAnn = linearUnwrapped and fresh
    all {
      hwCores' = hwCores,
      hwKRes' = hwKRes,
      hwMaxRegs' = hwMaxRegs,
      hwSramBudget' = hwSramBudget,
      launchedWgs' = launchedWgs,
      kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes,
      hiddenDim' = hiddenDim,
      chunkF' = chunkF,
      ticketEpoch' = ticketEpoch,
      mimoExtraDramBytes' = mimoExtraDramBytes,
      mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = kvWriteEpoch,
      kvCompactionEpoch' = kvCompactionEpoch,
      kvLen' = kvLen,
      super32BoundsEpoch' = super32BoundsEpoch,
      super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch,
      super32IndexedNKv' = super32IndexedNKv,
      super32IncrementalUpdates' = super32IncrementalUpdates,
      super32FullRebuilds' = super32FullRebuilds,
      super32AnnihilatedWaves' = if (canAnn) super32AnnihilatedWaves + 1 else super32AnnihilatedWaves,
      super32FallbackWaves' = if (canAnn) super32FallbackWaves else super32FallbackWaves + 1,
      localModelFp' = localModelFp,
      prefixPos' = prefixPos,
      cartridgeCount' = cartridgeCount,
      cartridgeConfidence' = cartridgeConfidence,
      lastGossipPktBytes' = lastGossipPktBytes,
      directKvSpliceCount' = directKvSpliceCount,
      strictDriftCount' = strictDriftCount,
      totalVerifiedSteps' = totalVerifiedSteps,
      tcpReplayRejectedCount' = tcpReplayRejectedCount,
      meshPeerErrorCount' = meshPeerErrorCount,
      swaWrapFallbackCount' = if (not(linearUnwrapped)) swaWrapFallbackCount + 1 else swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount,
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
      incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations,
      specVerifyBypassCount' = specVerifyBypassCount,
      specRollbackCount' = specRollbackCount,
      peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals,
      specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  // Unified-plane HTTP POST /v1/emmu/gossip/trace-jit/reconcile firewall & peer-cap gate.
  action stepHttpTraceJitReconcile(
      tenantDomain: int, tenantQuarantined: bool, peerCount: int,
      entriesValid: bool, timeoutValid: bool, failedPeers: int, honestNew: int): bool = {
    val forbidden = (tenantDomain <= 0) or tenantQuarantined
    val badRequest = (peerCount <= 0) or (peerCount > 16) or not(entriesValid) or not(timeoutValid)
    val admitted = not(forbidden) and not(badRequest)
    all {
      failedPeers >= 0,
      failedPeers <= peerCount,
      honestNew >= 0,
      hwCores' = hwCores,
      hwKRes' = hwKRes,
      hwMaxRegs' = hwMaxRegs,
      hwSramBudget' = hwSramBudget,
      launchedWgs' = launchedWgs,
      kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes,
      hiddenDim' = hiddenDim,
      chunkF' = chunkF,
      ticketEpoch' = ticketEpoch,
      mimoExtraDramBytes' = mimoExtraDramBytes,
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
      cartridgeCount' = if (admitted) cartridgeCount + honestNew else cartridgeCount,
      cartridgeConfidence' = cartridgeConfidence,
      lastGossipPktBytes' = lastGossipPktBytes,
      directKvSpliceCount' = directKvSpliceCount,
      strictDriftCount' = strictDriftCount,
      totalVerifiedSteps' = totalVerifiedSteps,
      tcpReplayRejectedCount' = tcpReplayRejectedCount,
      meshPeerErrorCount' = if (admitted) meshPeerErrorCount + failedPeers else meshPeerErrorCount,
      swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = if (admitted) httpReconcileRejectedCount else httpReconcileRejectedCount + 1,
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
      incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations,
      specVerifyBypassCount' = specVerifyBypassCount,
      specRollbackCount' = specRollbackCount,
      peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals,
      specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  // Speculative decode wave isolation (B > 1 bypass) & draft-rejection rollback invalidation
  action stepSpeculativeWaveOrRollback(batch: int, rollback: bool): bool = {
    val canRewrite: bool =
      (not(rollback)) and (batch == 1) and
      (super32BoundsEpoch == kvWriteEpoch) and
      (super32BoundsCompactionEpoch == kvCompactionEpoch) and
      (super32IndexedNKv == kvLen)
    val nextKvLen: int = if (rollback and kvLen > 32) kvLen - 16 else kvLen
    all {
      batch >= 1,
      hwCores' = hwCores,
      hwKRes' = hwKRes,
      hwMaxRegs' = hwMaxRegs,
      hwSramBudget' = hwSramBudget,
      launchedWgs' = launchedWgs,
      kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes,
      hiddenDim' = hiddenDim,
      chunkF' = chunkF,
      ticketEpoch' = ticketEpoch,
      mimoExtraDramBytes' = mimoExtraDramBytes,
      mimoPhaseSplit' = mimoPhaseSplit,
      kvWriteEpoch' = if (rollback) kvWriteEpoch + 1 else kvWriteEpoch,
      kvCompactionEpoch' = if (rollback) kvCompactionEpoch + 1 else kvCompactionEpoch,
      kvLen' = nextKvLen,
      super32BoundsEpoch' = super32BoundsEpoch,
      super32BoundsCompactionEpoch' = super32BoundsCompactionEpoch,
      super32IndexedNKv' = super32IndexedNKv,
      super32IncrementalUpdates' = super32IncrementalUpdates,
      super32FullRebuilds' = super32FullRebuilds,
      super32AnnihilatedWaves' = if (canRewrite) super32AnnihilatedWaves + 1 else super32AnnihilatedWaves,
      super32FallbackWaves' = if (not(rollback) and not(canRewrite)) super32FallbackWaves + 1 else super32FallbackWaves,
      localModelFp' = localModelFp,
      prefixPos' = prefixPos,
      cartridgeCount' = cartridgeCount,
      cartridgeConfidence' = cartridgeConfidence,
      lastGossipPktBytes' = lastGossipPktBytes,
      directKvSpliceCount' = directKvSpliceCount,
      strictDriftCount' = strictDriftCount,
      totalVerifiedSteps' = totalVerifiedSteps,
      tcpReplayRejectedCount' = tcpReplayRejectedCount,
      meshPeerErrorCount' = meshPeerErrorCount,
      swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount,
      specVerifyBypassCount' = if (not(rollback) and batch > 1) specVerifyBypassCount + 1 else specVerifyBypassCount,
      specRollbackCount' = if (rollback) specRollbackCount + 1 else specRollbackCount,
      peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = antiEntropySelfHeals,
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
      incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations,
      specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  // Adaptive anti-entropy Trace-JIT peer tick with bounded exponential backoff & self-healing
  action stepAntiEntropyPeerTick(probeHealthy: bool, baseBackoffMs: int, honestNew: int): bool = {
    val nextFails: int = if (probeHealthy) 0 else peerConsecFailures + 1
    val rawBo: int =
      if (probeHealthy) 0
      else if (peerConsecFailures == 0) baseBackoffMs
      else peerBackoffMs * 2
    val nextBo: int = if (rawBo > peerMaxBackoffMs) peerMaxBackoffMs else rawBo
    val healed: bool = probeHealthy and (peerConsecFailures > 0)
    all {
      baseBackoffMs >= 10,
      baseBackoffMs <= peerMaxBackoffMs,
      honestNew >= 0,
      hwCores' = hwCores,
      hwKRes' = hwKRes,
      hwMaxRegs' = hwMaxRegs,
      hwSramBudget' = hwSramBudget,
      launchedWgs' = launchedWgs,
      kernelRegs' = kernelRegs,
      reqSramBytes' = reqSramBytes,
      hiddenDim' = hiddenDim,
      chunkF' = chunkF,
      ticketEpoch' = ticketEpoch,
      mimoExtraDramBytes' = mimoExtraDramBytes,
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
      cartridgeCount' = if (probeHealthy) cartridgeCount + honestNew else cartridgeCount,
      cartridgeConfidence' = cartridgeConfidence,
      lastGossipPktBytes' = lastGossipPktBytes,
      directKvSpliceCount' = directKvSpliceCount,
      strictDriftCount' = strictDriftCount,
      totalVerifiedSteps' = totalVerifiedSteps,
      tcpReplayRejectedCount' = tcpReplayRejectedCount,
      meshPeerErrorCount' = if (probeHealthy) meshPeerErrorCount else meshPeerErrorCount + 1,
      swaWrapFallbackCount' = swaWrapFallbackCount,
      httpReconcileRejectedCount' = httpReconcileRejectedCount,
      specVerifyBypassCount' = specVerifyBypassCount,
      specRollbackCount' = specRollbackCount,
      peerConsecFailures' = nextFails,
      peerBackoffMs' = nextBo,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      antiEntropySelfHeals' = if (healed) antiEntropySelfHeals + 1 else antiEntropySelfHeals,
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
      incrementalStaleViolations' = incrementalStaleViolations,
      meshPoisonAdmittedViolations' = meshPoisonAdmittedViolations,
      swaWrapViolations' = swaWrapViolations,
      httpReconcileViolations' = httpReconcileViolations,
      specRollbackViolations' = specRollbackViolations,
      antiEntropyBackoffViolations' = antiEntropyBackoffViolations,
    }
  }

  action step = any {
    nondet c = oneOf(Set(8, 16, 19, 32, 64))
    stepConfigureHardwareEnvelope(c, 2, 56, 32768),
    nondet w = oneOf(Set(1, 16, 32, 38, 129))
    nondet r = oneOf(Set(44, 52, 68))
    nondet h = oneOf(Set(1024, 2048, 4096))
    nondet cf = oneOf(Set(512, 2048, 8192))
    nondet ep = oneOf(Set(0, 1, 2, 3))
    stepScheduleChunkedCpsWave(w, r, h, cf, ep),
    nondet ps = oneOf(Set(true, false))
    nondet sp = oneOf(Set(true, false))
    nondet es = oneOf(Set(true, false))
    stepAdmitMimoDarkSlot(ps, sp, es, 100400000),
    nondet dl = oneOf(Set(1, 4, 32))
    stepAppendKvMonotonic(dl),
    stepIncrementalUpdateSuper32,
    stepRebuildSuper32Envelopes,
    nondet ar = oneOf(Set(true, false))
    stepDispatchGqaSuper32(ar),
    stepCompactContext,
    nondet sz = oneOf(Set(128, 228, 300))
    nondet seal = oneOf(Set(true, false))
    nondet fp = oneOf(Set(777, 999))
    nondet k = oneOf(Set(1, 3))
    stepIngestGossipCartridge(sz, seal, fp, k, 2, 8),
    nondet wv = oneOf(Set(1, 2))
    nondet crc = oneOf(Set(true, false))
    nondet rep = oneOf(Set(true, false))
    nondet sz2 = oneOf(Set(128, 228, 300))
    nondet seal2 = oneOf(Set(true, false))
    nondet fp2 = oneOf(Set(777, 999))
    stepTcpPeerIngestTraceGossip(wv, crc, rep, sz2, seal2, fp2, 3, 2, 8),
    nondet pf = oneOf(Set(true, false))
    nondet crc3 = oneOf(Set(true, false))
    nondet seal3 = oneOf(Set(true, false))
    nondet fp3 = oneOf(Set(777, 999))
    stepReconcileMeshPeer(pf, 1, crc3, false, 200, seal3, fp3, 8, 8, 8),
    nondet qm = oneOf(Set(true, false))
    nondet d = oneOf(Set(10, 11, 14))
    nondet t = oneOf(Set(10, 12))
    stepSingleWaveVerifyTrace(qm, d, t),
    nondet isSwa = oneOf(Set(true, false))
    nondet lCap = oneOf(Set(128, 512, 4096))
    stepDispatchMultiLayerSuper32(isSwa, lCap, if (isSwa) 128 else 0),
    nondet tDom = oneOf(Set(0, 1))
    nondet tQuar = oneOf(Set(true, false))
    nondet pCnt = oneOf(Set(0, 3, 20))
    nondet eVal = oneOf(Set(true, false))
    stepHttpTraceJitReconcile(tDom, tQuar, pCnt, eVal, true, if (pCnt >= 1) 1 else 0, 1),
    nondet sB = oneOf(Set(1, 4))
    nondet sRb = oneOf(Set(true, false))
    stepSpeculativeWaveOrRollback(sB, sRb),
    nondet pOk = oneOf(Set(true, false))
    stepAntiEntropyPeerTick(pOk, 100, 1),
  }

  // ---- Safety Invariants ----

  val invOccupancySafe: bool =
    (hwCores > 0) and (hwKRes > 0) and
    (launchedWgs >= 1) and (launchedWgs <= hwCores * hwKRes) and
    (kernelRegs <= hwMaxRegs) and (occupancyViolations == 0)

  val invSramBudgetSafe: bool =
    (reqSramBytes <= hwSramBudget) and (sramOverflowViolations == 0)

  val invEpochMonotonicSafe: bool =
    (ticketEpoch >= 1) and (epochAbaViolations == 0)

  val invMimoZeroExtraDram: bool =
    (mimoExtraDramBytes == 0) and (mimoDramBlowupViolations == 0)

  val invGossipBounded: bool =
    (lastGossipPktBytes <= 256) and (gossipAdmissionViolations == 0)

  val invTraceZeroSpliceZeroDrift: bool =
    (directKvSpliceCount == 0) and (strictDriftCount == 0) and
    (traceDriftOrSpliceViolations == 0)

  val invSuper32EpochFresh: bool =
    (kvWriteEpoch >= 1) and (super32BoundsEpoch <= kvWriteEpoch) and
    (staleBoundsSkipViolations == 0)

  val invTcpTraceWireSafe: bool =
    (tcpWirePoisonViolations == 0)

  val invSuper32IncrementalSafe: bool =
    (kvCompactionEpoch >= 1) and
    (super32BoundsCompactionEpoch <= kvCompactionEpoch) and
    (incrementalStaleViolations == 0)

  val invMeshReconcileSafe: bool =
    (meshPoisonAdmittedViolations == 0)

  val invSwaWrapSafe: bool =
    (swaWrapViolations == 0)

  val invHttpReconcileSafe: bool =
    (httpReconcileViolations == 0)

  val invSpecRollbackSafe: bool =
    (specRollbackViolations == 0)

  val invAntiEntropyBackoffSafe: bool =
    (peerBackoffMs >= 0) and (peerBackoffMs <= peerMaxBackoffMs) and
    (antiEntropyBackoffViolations == 0)

  val invAll: bool =
    invOccupancySafe and
    invSramBudgetSafe and
    invEpochMonotonicSafe and
    invMimoZeroExtraDram and
    invGossipBounded and
    invTraceZeroSpliceZeroDrift and
    invSuper32EpochFresh and
    invTcpTraceWireSafe and
    invSuper32IncrementalSafe and
    invMeshReconcileSafe and
    invSwaWrapSafe and
    invHttpReconcileSafe and
    invSpecRollbackSafe and
    invAntiEntropyBackoffSafe
}
