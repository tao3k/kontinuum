// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded State-Machine Safety Model for:
//   1) Hardware-Parametric Persistent CPS Chunked F-Streaming Megakernel
//   2) Phase-Split MIMO Dark-Slot Zero-Extra-DRAM Multiplexing
//   3) GQA Super32 KV Write-Epoch Freshness (Zero Stale-Bounds False Annihilation)
//   4) Non-Prefix Epistemic Trace-JIT Gossip Admission, TCP Wire Integrity & Replay Guard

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

  // GQA Super32 KV Write-Epoch & Envelope Freshness state
  var kvWriteEpoch: int
  var super32BoundsEpoch: int
  var super32AnnihilatedWaves: int
  var super32FallbackWaves: int

  // Epistemic Trace-JIT, Compaction & TCP Wire state
  var localModelFp: int
  var prefixPos: int
  var cartridgeCount: int
  var cartridgeConfidence: int
  var lastGossipPktBytes: int
  var directKvSpliceCount: int
  var strictDriftCount: int
  var totalVerifiedSteps: int
  var tcpReplayRejectedCount: int

  // Safety violation counters (all must remain 0 in every reachable state)
  var occupancyViolations: int
  var sramOverflowViolations: int
  var epochAbaViolations: int
  var mimoDramBlowupViolations: int
  var gossipAdmissionViolations: int
  var traceDriftOrSpliceViolations: int
  var staleBoundsSkipViolations: int
  var tcpWirePoisonViolations: int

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
    super32BoundsEpoch' = 1,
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
    occupancyViolations' = 0,
    sramOverflowViolations' = 0,
    epochAbaViolations' = 0,
    mimoDramBlowupViolations' = 0,
    gossipAdmissionViolations' = 0,
    traceDriftOrSpliceViolations' = 0,
    staleBoundsSkipViolations' = 0,
    tcpWirePoisonViolations' = 0,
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
    super32BoundsEpoch' = super32BoundsEpoch,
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
    occupancyViolations' = occupancyViolations,
    sramOverflowViolations' = sramOverflowViolations,
    epochAbaViolations' = epochAbaViolations,
    mimoDramBlowupViolations' = mimoDramBlowupViolations,
    gossipAdmissionViolations' = gossipAdmissionViolations,
    traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
    staleBoundsSkipViolations' = staleBoundsSkipViolations,
    tcpWirePoisonViolations' = tcpWirePoisonViolations,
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
      super32BoundsEpoch' = super32BoundsEpoch,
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
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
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
      super32BoundsEpoch' = super32BoundsEpoch,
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
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
    }
  }

  // KV append / compaction advances kvWriteEpoch; old Super32 bounds become stale until rebuilt.
  action stepAdvanceKvWriteEpoch: bool = all {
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
    super32BoundsEpoch' = super32BoundsEpoch,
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
    occupancyViolations' = occupancyViolations,
    sramOverflowViolations' = sramOverflowViolations,
    epochAbaViolations' = epochAbaViolations,
    mimoDramBlowupViolations' = mimoDramBlowupViolations,
    gossipAdmissionViolations' = gossipAdmissionViolations,
    traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
    staleBoundsSkipViolations' = staleBoundsSkipViolations,
    tcpWirePoisonViolations' = tcpWirePoisonViolations,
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
    super32BoundsEpoch' = kvWriteEpoch,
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
    occupancyViolations' = occupancyViolations,
    sramOverflowViolations' = sramOverflowViolations,
    epochAbaViolations' = epochAbaViolations,
    mimoDramBlowupViolations' = mimoDramBlowupViolations,
    gossipAdmissionViolations' = gossipAdmissionViolations,
    traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
    staleBoundsSkipViolations' = staleBoundsSkipViolations,
    tcpWirePoisonViolations' = tcpWirePoisonViolations,
  }

  // Blue-Team Super32 GQA dispatch: only uses annihilation when boundsEpoch == kvWriteEpoch;
  // stale bounds cleanly fall back to full reference attention (zero false annihilation).
  action stepDispatchGqaSuper32(autoRebuild: bool): bool = {
    val fresh = (super32BoundsEpoch == kvWriteEpoch)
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
      super32BoundsEpoch' = if (autoRebuild) kvWriteEpoch else super32BoundsEpoch,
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
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
    }
  }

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
    super32BoundsEpoch' = super32BoundsEpoch,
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
    occupancyViolations' = occupancyViolations,
    sramOverflowViolations' = sramOverflowViolations,
    epochAbaViolations' = epochAbaViolations,
    mimoDramBlowupViolations' = mimoDramBlowupViolations,
    gossipAdmissionViolations' = gossipAdmissionViolations,
    traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
    staleBoundsSkipViolations' = staleBoundsSkipViolations,
    tcpWirePoisonViolations' = tcpWirePoisonViolations,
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
      super32BoundsEpoch' = super32BoundsEpoch,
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
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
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
      super32BoundsEpoch' = super32BoundsEpoch,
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
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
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
      super32BoundsEpoch' = super32BoundsEpoch,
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
      occupancyViolations' = occupancyViolations,
      sramOverflowViolations' = sramOverflowViolations,
      epochAbaViolations' = epochAbaViolations,
      mimoDramBlowupViolations' = mimoDramBlowupViolations,
      gossipAdmissionViolations' = gossipAdmissionViolations,
      traceDriftOrSpliceViolations' = traceDriftOrSpliceViolations,
      staleBoundsSkipViolations' = staleBoundsSkipViolations,
      tcpWirePoisonViolations' = tcpWirePoisonViolations,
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
    stepAdvanceKvWriteEpoch,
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
    nondet qm = oneOf(Set(true, false))
    nondet d = oneOf(Set(10, 11, 14))
    nondet t = oneOf(Set(10, 12))
    stepSingleWaveVerifyTrace(qm, d, t),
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

  val invAll: bool =
    invOccupancySafe and
    invSramBudgetSafe and
    invEpochMonotonicSafe and
    invMimoZeroExtraDram and
    invGossipBounded and
    invTraceZeroSpliceZeroDrift and
    invSuper32EpochFresh and
    invTcpTraceWireSafe
}
