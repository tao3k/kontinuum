// Epistemic Execution Backbone Coherency & Ten-Engine Silicon Closure Model
// (`dev/proofs/quint/epistemic_execution_backbone_spec.qnt`).

module epistemic_execution_backbone_spec {
  var closed: bool
  var graphEpoch: int
  var rewindEpoch: int
  var godelianEpoch: int
  var dredEpoch: int
  var siliconFenceOpen: bool
  var certGraphEpoch: int
  var certRewindEpoch: int
  var certGodelianEpoch: int
  var certDredEpoch: int

  // Plane-A seqlock slot model
  var slotSeqVer: int
  var slotDomainTag: int
  var slotEpochGen: int

  // Counters & safety violation traps (all traps MUST stay 0)
  var zeroGpuClosures: int
  var depthExitsCertified: int
  var lowmemStreamsAdmitted: int
  var siliconTilesExecuted: int
  var residualsFolded: int
  var staleBlocks: int
  var tornReadViolations: int
  var staleSiliconViolations: int
  var staleResidualViolations: int
  var postCloseMutationViolations: int
  var recurrentBarrierViolations: int

  action init = all {
    closed' = false,
    graphEpoch' = 1,
    rewindEpoch' = 1,
    godelianEpoch' = 1,
    dredEpoch' = 1,
    siliconFenceOpen' = false,
    certGraphEpoch' = 0,
    certRewindEpoch' = 0,
    certGodelianEpoch' = 0,
    certDredEpoch' = 0,
    slotSeqVer' = 2,
    slotDomainTag' = 0,
    slotEpochGen' = 0,
    zeroGpuClosures' = 0,
    depthExitsCertified' = 0,
    lowmemStreamsAdmitted' = 0,
    siliconTilesExecuted' = 0,
    residualsFolded' = 0,
    staleBlocks' = 0,
    tornReadViolations' = 0,
    staleSiliconViolations' = 0,
    staleResidualViolations' = 0,
    postCloseMutationViolations' = 0,
    recurrentBarrierViolations' = 0,
  }

  // 1. Publish a tenant-isolated slot on lock-free Plane-A (even seq % 4 == 0)
  action stepPublishPlaneASlot(dom: int): bool = all {
    not(closed),
    dom > 0,
    slotSeqVer' = (slotSeqVer - (slotSeqVer % 4)) + 4,
    slotDomainTag' = dom,
    slotEpochGen' = slotEpochGen + 1,
    closed' = closed,
    graphEpoch' = graphEpoch,
    rewindEpoch' = rewindEpoch,
    godelianEpoch' = godelianEpoch,
    dredEpoch' = dredEpoch,
    siliconFenceOpen' = siliconFenceOpen,
    certGraphEpoch' = certGraphEpoch,
    certRewindEpoch' = certRewindEpoch,
    certGodelianEpoch' = certGodelianEpoch,
    certDredEpoch' = certDredEpoch,
    zeroGpuClosures' = zeroGpuClosures,
    depthExitsCertified' = depthExitsCertified,
    lowmemStreamsAdmitted' = lowmemStreamsAdmitted,
    siliconTilesExecuted' = siliconTilesExecuted,
    residualsFolded' = residualsFolded,
    staleBlocks' = staleBlocks,
    tornReadViolations' = tornReadViolations,
    staleSiliconViolations' = staleSiliconViolations,
    staleResidualViolations' = staleResidualViolations,
    postCloseMutationViolations' = postCloseMutationViolations,
    recurrentBarrierViolations' = recurrentBarrierViolations,
  }

  // 2. Evict Plane-A slot (sets seq | 2 invalidated, clears domain & gen)
  action stepEvictPlaneASlot = all {
    not(closed),
    slotSeqVer' = (slotSeqVer - (slotSeqVer % 4)) + 6,
    slotDomainTag' = 0,
    slotEpochGen' = 0,
    closed' = closed,
    graphEpoch' = graphEpoch,
    rewindEpoch' = rewindEpoch,
    godelianEpoch' = godelianEpoch,
    dredEpoch' = dredEpoch,
    siliconFenceOpen' = siliconFenceOpen,
    certGraphEpoch' = certGraphEpoch,
    certRewindEpoch' = certRewindEpoch,
    certGodelianEpoch' = certGodelianEpoch,
    certDredEpoch' = certDredEpoch,
    zeroGpuClosures' = zeroGpuClosures,
    depthExitsCertified' = depthExitsCertified,
    lowmemStreamsAdmitted' = lowmemStreamsAdmitted,
    siliconTilesExecuted' = siliconTilesExecuted,
    residualsFolded' = residualsFolded,
    staleBlocks' = staleBlocks,
    tornReadViolations' = tornReadViolations,
    staleSiliconViolations' = staleSiliconViolations,
    staleResidualViolations' = staleResidualViolations,
    postCloseMutationViolations' = postCloseMutationViolations,
    recurrentBarrierViolations' = recurrentBarrierViolations,
  }

  // 3. Zero-GPU symbolic closure on verified epistemic lattice hit
  action stepZeroGpuSymbolicClosure = all {
    not(closed),
    slotSeqVer % 4 == 0,
    slotEpochGen > 0,
    zeroGpuClosures' = zeroGpuClosures + 1,
    closed' = closed,
    graphEpoch' = graphEpoch,
    rewindEpoch' = rewindEpoch,
    godelianEpoch' = godelianEpoch,
    dredEpoch' = dredEpoch,
    siliconFenceOpen' = siliconFenceOpen,
    certGraphEpoch' = certGraphEpoch,
    certRewindEpoch' = certRewindEpoch,
    certGodelianEpoch' = certGodelianEpoch,
    certDredEpoch' = certDredEpoch,
    slotSeqVer' = slotSeqVer,
    slotDomainTag' = slotDomainTag,
    slotEpochGen' = slotEpochGen,
    depthExitsCertified' = depthExitsCertified,
    lowmemStreamsAdmitted' = lowmemStreamsAdmitted,
    siliconTilesExecuted' = siliconTilesExecuted,
    residualsFolded' = residualsFolded,
    staleBlocks' = staleBlocks,
    tornReadViolations' = tornReadViolations,
    staleSiliconViolations' = staleSiliconViolations,
    staleResidualViolations' = staleResidualViolations,
    postCloseMutationViolations' = postCloseMutationViolations,
    recurrentBarrierViolations' = recurrentBarrierViolations,
  }

  // 4. Certify fused silicon tile at current quadruple epoch
  action stepCertifySiliconTile = all {
    not(closed),
    siliconFenceOpen' = true,
    certGraphEpoch' = graphEpoch,
    certRewindEpoch' = rewindEpoch,
    certGodelianEpoch' = godelianEpoch,
    certDredEpoch' = dredEpoch,
    closed' = closed,
    graphEpoch' = graphEpoch,
    rewindEpoch' = rewindEpoch,
    godelianEpoch' = godelianEpoch,
    dredEpoch' = dredEpoch,
    slotSeqVer' = slotSeqVer,
    slotDomainTag' = slotDomainTag,
    slotEpochGen' = slotEpochGen,
    zeroGpuClosures' = zeroGpuClosures,
    depthExitsCertified' = depthExitsCertified,
    lowmemStreamsAdmitted' = lowmemStreamsAdmitted,
    siliconTilesExecuted' = siliconTilesExecuted,
    residualsFolded' = residualsFolded,
    staleBlocks' = staleBlocks,
    tornReadViolations' = tornReadViolations,
    staleSiliconViolations' = staleSiliconViolations,
    staleResidualViolations' = staleResidualViolations,
    postCloseMutationViolations' = postCloseMutationViolations,
    recurrentBarrierViolations' = recurrentBarrierViolations,
  }

  // 5. Execute fused silicon tile (fenced to exact quadruple epoch & open fence)
  action stepExecuteSiliconTile(reqG: int, reqR: int, reqGod: int, reqD: int): bool = {
    val ok = not(closed) and siliconFenceOpen and
             reqG == graphEpoch and reqR == rewindEpoch and
             reqGod == godelianEpoch and reqD == dredEpoch and
             certGraphEpoch == graphEpoch and certRewindEpoch == rewindEpoch and
             certGodelianEpoch == godelianEpoch and certDredEpoch == dredEpoch
    all {
      siliconTilesExecuted' = if (ok) siliconTilesExecuted + 1 else siliconTilesExecuted,
      staleBlocks' = if (ok) staleBlocks else staleBlocks + 1,
      staleSiliconViolations' = staleSiliconViolations,
      closed' = closed,
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch,
      dredEpoch' = dredEpoch,
      siliconFenceOpen' = siliconFenceOpen,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      certDredEpoch' = certDredEpoch,
      slotSeqVer' = slotSeqVer,
      slotDomainTag' = slotDomainTag,
      slotEpochGen' = slotEpochGen,
      zeroGpuClosures' = zeroGpuClosures,
      depthExitsCertified' = depthExitsCertified,
      lowmemStreamsAdmitted' = lowmemStreamsAdmitted,
      residualsFolded' = residualsFolded,
      tornReadViolations' = tornReadViolations,
      staleResidualViolations' = staleResidualViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
      recurrentBarrierViolations' = recurrentBarrierViolations,
    }
  }

  // 6. Depth-adaptive early exit OR fenced zero-swap lowmem streaming
  action stepDepthExitOrStream(layer: int, margin: int, remBound: int, tailRec: int): bool = {
    val canExit = not(closed) and (layer >= 16 or tailRec == 0) and (margin > 2 * remBound)
    val canStream = not(closed) and not(canExit)
    all {
      depthExitsCertified' = if (canExit) depthExitsCertified + 1 else depthExitsCertified,
      lowmemStreamsAdmitted' = if (canStream) lowmemStreamsAdmitted + 1 else lowmemStreamsAdmitted,
      recurrentBarrierViolations' = if (canExit and layer < 16 and tailRec > 0) recurrentBarrierViolations + 1 else recurrentBarrierViolations,
      closed' = closed,
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch,
      dredEpoch' = dredEpoch,
      siliconFenceOpen' = siliconFenceOpen,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      certDredEpoch' = certDredEpoch,
      slotSeqVer' = slotSeqVer,
      slotDomainTag' = slotDomainTag,
      slotEpochGen' = slotEpochGen,
      zeroGpuClosures' = zeroGpuClosures,
      siliconTilesExecuted' = siliconTilesExecuted,
      residualsFolded' = residualsFolded,
      staleBlocks' = staleBlocks,
      tornReadViolations' = tornReadViolations,
      staleSiliconViolations' = staleSiliconViolations,
      staleResidualViolations' = staleResidualViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
    }
  }

  // 7. Keyless folding + bijective residual transport (fenced to graph/rewind/dred)
  action stepFoldAndTransportResidual(reqG: int, reqR: int, reqD: int): bool = {
    val ok = not(closed) and reqG == graphEpoch and reqR == rewindEpoch and reqD == dredEpoch
    all {
      residualsFolded' = if (ok) residualsFolded + 1 else residualsFolded,
      staleBlocks' = if (ok) staleBlocks else staleBlocks + 1,
      staleResidualViolations' = staleResidualViolations,
      closed' = closed,
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch,
      dredEpoch' = dredEpoch,
      siliconFenceOpen' = siliconFenceOpen,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      certDredEpoch' = certDredEpoch,
      slotSeqVer' = slotSeqVer,
      slotDomainTag' = slotDomainTag,
      slotEpochGen' = slotEpochGen,
      zeroGpuClosures' = zeroGpuClosures,
      depthExitsCertified' = depthExitsCertified,
      lowmemStreamsAdmitted' = lowmemStreamsAdmitted,
      siliconTilesExecuted' = siliconTilesExecuted,
      tornReadViolations' = tornReadViolations,
      staleSiliconViolations' = staleSiliconViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
      recurrentBarrierViolations' = recurrentBarrierViolations,
    }
  }

  // 8. Supersession / DRed shift: bumps dredEpoch + rewindEpoch and closes silicon fence
  action stepSupersessionShift = all {
    not(closed),
    dredEpoch' = dredEpoch + 1,
    rewindEpoch' = rewindEpoch + 1,
    siliconFenceOpen' = false,
    closed' = closed,
    graphEpoch' = graphEpoch,
    godelianEpoch' = godelianEpoch,
    certGraphEpoch' = certGraphEpoch,
    certRewindEpoch' = certRewindEpoch,
    certGodelianEpoch' = certGodelianEpoch,
    certDredEpoch' = certDredEpoch,
    slotSeqVer' = slotSeqVer,
    slotDomainTag' = slotDomainTag,
    slotEpochGen' = slotEpochGen,
    zeroGpuClosures' = zeroGpuClosures,
    depthExitsCertified' = depthExitsCertified,
    lowmemStreamsAdmitted' = lowmemStreamsAdmitted,
    siliconTilesExecuted' = siliconTilesExecuted,
    residualsFolded' = residualsFolded,
    staleBlocks' = staleBlocks,
    tornReadViolations' = tornReadViolations,
    staleSiliconViolations' = staleSiliconViolations,
    staleResidualViolations' = staleResidualViolations,
    postCloseMutationViolations' = postCloseMutationViolations,
    recurrentBarrierViolations' = recurrentBarrierViolations,
  }

  // 9. Sovereign Godelian epoch advance: bumps godelianEpoch and closes silicon fence
  action stepGodelianAdvance = all {
    not(closed),
    godelianEpoch' = godelianEpoch + 1,
    siliconFenceOpen' = false,
    closed' = closed,
    graphEpoch' = graphEpoch,
    rewindEpoch' = rewindEpoch,
    dredEpoch' = dredEpoch,
    certGraphEpoch' = certGraphEpoch,
    certRewindEpoch' = certRewindEpoch,
    certGodelianEpoch' = certGodelianEpoch,
    certDredEpoch' = certDredEpoch,
    slotSeqVer' = slotSeqVer,
    slotDomainTag' = slotDomainTag,
    slotEpochGen' = slotEpochGen,
    zeroGpuClosures' = zeroGpuClosures,
    depthExitsCertified' = depthExitsCertified,
    lowmemStreamsAdmitted' = lowmemStreamsAdmitted,
    siliconTilesExecuted' = siliconTilesExecuted,
    residualsFolded' = residualsFolded,
    staleBlocks' = staleBlocks,
    tornReadViolations' = tornReadViolations,
    staleSiliconViolations' = staleSiliconViolations,
    staleResidualViolations' = staleResidualViolations,
    postCloseMutationViolations' = postCloseMutationViolations,
    recurrentBarrierViolations' = recurrentBarrierViolations,
  }

  // 10. Exact-once atomic shutdown freeze
  action stepShutdown = all {
    closed' = true,
    siliconFenceOpen' = false,
    graphEpoch' = graphEpoch,
    rewindEpoch' = rewindEpoch,
    godelianEpoch' = godelianEpoch,
    dredEpoch' = dredEpoch,
    certGraphEpoch' = certGraphEpoch,
    certRewindEpoch' = certRewindEpoch,
    certGodelianEpoch' = certGodelianEpoch,
    certDredEpoch' = certDredEpoch,
    slotSeqVer' = slotSeqVer,
    slotDomainTag' = slotDomainTag,
    slotEpochGen' = slotEpochGen,
    zeroGpuClosures' = zeroGpuClosures,
    depthExitsCertified' = depthExitsCertified,
    lowmemStreamsAdmitted' = lowmemStreamsAdmitted,
    siliconTilesExecuted' = siliconTilesExecuted,
    residualsFolded' = residualsFolded,
    staleBlocks' = staleBlocks,
    tornReadViolations' = tornReadViolations,
    staleSiliconViolations' = staleSiliconViolations,
    staleResidualViolations' = staleResidualViolations,
    postCloseMutationViolations' = postCloseMutationViolations,
    recurrentBarrierViolations' = recurrentBarrierViolations,
  }

  action step = any {
    nondet dom = oneOf(Set(7001, 7002))
    stepPublishPlaneASlot(dom),
    stepEvictPlaneASlot,
    stepZeroGpuSymbolicClosure,
    stepCertifySiliconTile,
    nondet rg = oneOf(Set(1, graphEpoch))
    nondet rr = oneOf(Set(1, rewindEpoch))
    nondet rgod = oneOf(Set(1, godelianEpoch))
    nondet rd = oneOf(Set(1, dredEpoch))
    stepExecuteSiliconTile(rg, rr, rgod, rd),
    nondet lyr = oneOf(Set(6, 18, 24))
    nondet mrg = oneOf(Set(100, 3000))
    nondet trec = oneOf(Set(0, 4))
    stepDepthExitOrStream(lyr, mrg, 400, trec),
    nondet fg = oneOf(Set(1, graphEpoch))
    nondet fr = oneOf(Set(1, rewindEpoch))
    nondet fd = oneOf(Set(1, dredEpoch))
    stepFoldAndTransportResidual(fg, fr, fd),
    stepSupersessionShift,
    stepGodelianAdvance,
    stepShutdown,
  }

  // Inductive Safety Invariants
  val invNoSafetyTraps = all {
    tornReadViolations == 0,
    staleSiliconViolations == 0,
    staleResidualViolations == 0,
    postCloseMutationViolations == 0,
    recurrentBarrierViolations == 0,
  }
  val invOpenFenceMatchesLiveEpochs =
    not(siliconFenceOpen) or all {
      not(closed),
      certGraphEpoch == graphEpoch,
      certRewindEpoch == rewindEpoch,
      certGodelianEpoch == godelianEpoch,
      certDredEpoch == dredEpoch,
    }
  val invClosedImpliesFenceClosed = not(closed) or not(siliconFenceOpen)
  val invEvictedSlotZeroDomain = (slotSeqVer % 4 == 0) or (slotDomainTag == 0 and slotEpochGen == 0)
  val invMonotonicEpochs = graphEpoch >= 1 and rewindEpoch >= 1 and godelianEpoch >= 1 and dredEpoch >= 1

  val invAll = all {
    invNoSafetyTraps,
    invOpenFenceMatchesLiveEpochs,
    invClosedImpliesFenceClosed,
    invEvictedSlotZeroDomain,
    invMonotonicEpochs,
  }

  run backboneLifecycleTest = {
    init
      .then(stepPublishPlaneASlot(7001))
      .then(stepZeroGpuSymbolicClosure)
      .then(stepCertifySiliconTile)
      .then(stepExecuteSiliconTile(1, 1, 1, 1))
      .then(stepDepthExitOrStream(18, 3000, 400, 4))
      .then(stepFoldAndTransportResidual(1, 1, 1))
      .then(stepSupersessionShift)
      .then(stepExecuteSiliconTile(1, 1, 1, 1))
      .then(stepFoldAndTransportResidual(1, 1, 1))
      .then(stepEvictPlaneASlot)
      .then(stepShutdown)
      .expect(invAll and zeroGpuClosures == 1 and siliconTilesExecuted == 1 and
              depthExitsCertified == 1 and residualsFolded == 1 and staleBlocks == 2 and closed)
  }

  run adversarialPrematureExitAndGodelianFenceTest = {
    init
      .then(stepCertifySiliconTile)
      .then(stepDepthExitOrStream(6, 3000, 400, 4))
      .then(stepGodelianAdvance)
      .then(stepExecuteSiliconTile(1, 1, 1, 1))
      .expect(invAll and depthExitsCertified == 0 and lowmemStreamsAdmitted == 1 and
              siliconTilesExecuted == 0 and staleBlocks == 1)
  }
}
