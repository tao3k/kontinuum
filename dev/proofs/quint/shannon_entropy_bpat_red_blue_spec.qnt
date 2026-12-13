// shannon_entropy_bpat_red_blue_spec.qnt
//
// Bounded concurrent Red-Team vs Blue-Team adversarial state machine for
// ADR-0246 (Ceiling #83): Shannon Predictive Entropy Law, BPAT Metric of Truth,
// Entropy-Gated Dynamic Tree Width, `Q4_0_GPU` Batch-Invariant `0-ULP` Gate,
// Lazy Terminal R1 + Lazy MoE KV Flush Multi-Turn Conservation, Root-Exact
// Branch-Capped MoE, and Single-CB Tail-Fused 1-Layer EAGLE-3 + 18K FR-Spec.
//
// Strict separation of formal verification duties:
//   - Unbounded universal mathematical theorems & counterexamples live in:
//     `dev/proofs/lean/ShannonEntropyBpatRedBlueSafety.lean`.
//   - This Quint module models ONLY bounded concurrent multi-turn interleavings,
//     lazy-sync vs cartridge-restore races, Gap G5 canonical flush ordering,
//     and 8 adversarial Red-Team mutant injections.

module shannon_entropy_bpat_red_blue_spec {

  // ---- Bounded Hardware & Entropy Constants (scaled x100 where fractional) ----
  pure val SCALE: int = 100
  pure val B1_BYTES_MB: int = 2380
  pure val MAX_OBS_FRAC_PCT: int = 25        // Maxwell's Demon: C_obs / C_full <= 25% of rel gain
  pure val MOE_SPINE_EXPERTS: int = 8
  pure val MOE_BRANCH_UNION_CAP: int = 16
  pure val MOE_LAZY_FLUSH_MIN_BURST: int = 12
  pure val EAGLE_RAM_MB: int = 64            // < 110 MB unified-memory budget
  pure val MAX_EAGLE_RAM_MB: int = 110

  // ---- Multi-Turn Tape & Lazy-Sync Conservation State ----
  var gpuPos: int
  var cartridgeLiveLen: int
  var logicalTapeLen: int
  var pendingR1Len: int
  var savedCartridgePos: int
  var hasCartridge: bool

  // ---- Entropy Governor & BPAT State ----
  var lastTier: int                          // 0=R0/R1, 1=Suffix, 2=EAGLE-3, 3=High-Surprisal B=1
  var lastChosenB: int
  var totalWaveBytesMb: int
  var totalObsBytesMb: int
  var totalAccToks: int
  var highSurprisalProbesBlocked: int
  var badColdProbeCount: int
  var observerViolationCount: int

  // ---- Batch-Invariant Q4_0_GPU 0-ULP & MoE Root-Exact Branch-Cap ----
  var q4GpuPacked: bool
  var batchInvariantDriftCount: int
  var moeDirtyCount: int
  var moeEagerShortFlushCount: int
  var moeLazyFlushCount: int
  var moeRootExactViolations: int
  var moeBranchUnionOverflowCount: int

  // ---- Single-CB Tail-Fused EAGLE-3 + 18K FR-Spec ----
  var eagleAttached: bool
  var eagleRamMb: int
  var eagleTailFusedWaves: int
  var eagleMemoryCapViolations: int
  var tapeDesyncViolations: int

  // ---- Banked Hybrid GDN+GQA Multi-Session MIMO (is_tree = 2, K in 1..8) ----
  var mimoBankAllocK: int
  var mimoActiveK: int
  var mimoHasRecurrent: bool
  var mimoBankedActive: bool
  var mimoBankRamMb: int
  var mimoCrossStreamAliasViolations: int
  var mimoOutOfBoundsViolations: int
  var mimoUnbankedRecurrentViolations: int

  // ---- Ping-Pong 1-Barrier Q4_0_GPU MMA & MoE Shared-Dense Pareto Crossover ----
  var ppSramBytes: int
  var ppSlotRaceViolations: int
  var ppBarrierPerIterMax: int
  var ppLmScratchOverflowViolations: int
  var ppMoeDenseAdmitted: bool
  var ppCrossoverRegSpillViolations: int
  var batchTile2dOobViolations: int
  var moeSparseRoiDefectCount: int
  var decodeB64RouteViolations: int
  var queueRecycleStaleViolations: int
  var dualK128PartitionViolations: int
  var narrowGdnTreeWriteViolations: int
  var moeMidBatchRegSpillViolations: int
  var splitKViolations: int
  var dflashMtpViolations: int
  var dflashTreeRollbackViolations: int
  var dualKRegM1Violations: int

  action init = all {
    gpuPos' = 10,
    cartridgeLiveLen' = 10,
    logicalTapeLen' = 10,
    pendingR1Len' = 0,
    savedCartridgePos' = 10,
    hasCartridge' = false,

    lastTier' = 3,
    lastChosenB' = 1,
    totalWaveBytesMb' = 0,
    totalObsBytesMb' = 0,
    totalAccToks' = 0,
    highSurprisalProbesBlocked' = 0,
    badColdProbeCount' = 0,
    observerViolationCount' = 0,

    q4GpuPacked' = true,
    batchInvariantDriftCount' = 0,
    moeDirtyCount' = 0,
    moeEagerShortFlushCount' = 0,
    moeLazyFlushCount' = 0,
    moeRootExactViolations' = 0,
    moeBranchUnionOverflowCount' = 0,

    eagleAttached' = true,
    eagleRamMb' = EAGLE_RAM_MB,
    eagleTailFusedWaves' = 0,
    eagleMemoryCapViolations' = 0,
    tapeDesyncViolations' = 0,

    mimoBankAllocK' = 0,
    mimoActiveK' = 0,
    mimoHasRecurrent' = false,
    mimoBankedActive' = false,
    mimoBankRamMb' = 0,
    mimoCrossStreamAliasViolations' = 0,
    mimoOutOfBoundsViolations' = 0,
    mimoUnbankedRecurrentViolations' = 0,
    ppSramBytes' = 0,
    ppSlotRaceViolations' = 0,
    ppBarrierPerIterMax' = 1,
    ppLmScratchOverflowViolations' = 0,
    ppMoeDenseAdmitted' = false,
    ppCrossoverRegSpillViolations' = 0,
    batchTile2dOobViolations' = 0,
    moeSparseRoiDefectCount' = 0,
    decodeB64RouteViolations' = 0,
    queueRecycleStaleViolations' = 0,
    dualK128PartitionViolations' = 0,
    narrowGdnTreeWriteViolations' = 0,
    moeMidBatchRegSpillViolations' = 0,
    splitKViolations' = 0,
    dflashMtpViolations' = 0,
    dflashTreeRollbackViolations' = 0,
    dualKRegM1Violations' = 0,
  }

  // ---- Action 1: Tier-0 Lazy Terminal R1 Span (0 ms GPU wave, preserves gpuPos == cartridgeLiveLen) ----
  action stepLazyTerminalR1(forcedToks: int): bool = all {
    forcedToks >= 1,
    forcedToks <= 32,
    pendingR1Len == 0,
    // Does NOT advance gpuPos or cartridgeLiveLen; records pendingR1Len & logicalTapeLen!
    gpuPos' = gpuPos,
    cartridgeLiveLen' = cartridgeLiveLen,
    logicalTapeLen' = logicalTapeLen + forcedToks,
    pendingR1Len' = forcedToks,
    savedCartridgePos' = savedCartridgePos,
    hasCartridge' = hasCartridge,
    lastTier' = 0,
    lastChosenB' = forcedToks,
    totalWaveBytesMb' = totalWaveBytesMb,    // 0 DRAM on terminal lazy R1!
    totalObsBytesMb' = totalObsBytesMb,
    totalAccToks' = totalAccToks + forcedToks,
    highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
    badColdProbeCount' = badColdProbeCount,
    observerViolationCount' = observerViolationCount,
    q4GpuPacked' = q4GpuPacked,
    batchInvariantDriftCount' = batchInvariantDriftCount,
    moeDirtyCount' = moeDirtyCount,
    moeEagerShortFlushCount' = moeEagerShortFlushCount,
    moeLazyFlushCount' = moeLazyFlushCount,
    moeRootExactViolations' = moeRootExactViolations,
    moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
    eagleAttached' = eagleAttached,
    eagleRamMb' = eagleRamMb,
    eagleTailFusedWaves' = eagleTailFusedWaves,
    eagleMemoryCapViolations' = eagleMemoryCapViolations,
    tapeDesyncViolations' = tapeDesyncViolations,
    mimoBankAllocK' = mimoBankAllocK,
    mimoActiveK' = mimoActiveK,
    mimoHasRecurrent' = mimoHasRecurrent,
    mimoBankedActive' = mimoBankedActive,
    mimoBankRamMb' = mimoBankRamMb,
    mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
    mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
    mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
    ppSramBytes' = ppSramBytes,
    ppSlotRaceViolations' = ppSlotRaceViolations,
    ppBarrierPerIterMax' = ppBarrierPerIterMax,
    ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
    ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
    ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
    batchTile2dOobViolations' = batchTile2dOobViolations,
    moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
    decodeB64RouteViolations' = decodeB64RouteViolations,
    queueRecycleStaleViolations' = queueRecycleStaleViolations,
    dualK128PartitionViolations' = dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
  }

  // ---- Action 2: Next-Turn Begin (folds pendingR1 + userDelta into ONE prefill wave!) ----
  action stepBeginNextTurn(userDelta: int): bool = all {
    userDelta >= 1,
    userDelta <= 32,
    // Total delta prefills (pendingR1Len + userDelta), syncing GPU to exact new logicalTapeLen!
    val newLen = logicalTapeLen + userDelta
    all {
      gpuPos' = newLen,
      cartridgeLiveLen' = newLen,
      logicalTapeLen' = newLen,
      pendingR1Len' = 0,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      lastTier' = lastTier,
      lastChosenB' = lastChosenB,
      totalWaveBytesMb' = totalWaveBytesMb,
      totalObsBytesMb' = totalObsBytesMb,
      totalAccToks' = totalAccToks,
      highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
      badColdProbeCount' = badColdProbeCount,
      observerViolationCount' = observerViolationCount,
      q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount,
      moeDirtyCount' = 0,   // Turn boundary folds any lazy MoE dirty KV cleanly!
      moeEagerShortFlushCount' = moeEagerShortFlushCount,
      moeLazyFlushCount' = if (moeDirtyCount > 0) moeLazyFlushCount + 1 else moeLazyFlushCount,
      moeRootExactViolations' = moeRootExactViolations,
      moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
      eagleAttached' = eagleAttached,
      eagleRamMb' = eagleRamMb,
      eagleTailFusedWaves' = eagleTailFusedWaves,
      eagleMemoryCapViolations' = eagleMemoryCapViolations,
      tapeDesyncViolations' = tapeDesyncViolations,
      mimoBankAllocK' = mimoBankAllocK,
      mimoActiveK' = mimoActiveK,
      mimoHasRecurrent' = mimoHasRecurrent,
      mimoBankedActive' = mimoBankedActive,
      mimoBankRamMb' = mimoBankRamMb,
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
      mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
      mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
      ppSramBytes' = ppSramBytes,
      ppSlotRaceViolations' = ppSlotRaceViolations,
      ppBarrierPerIterMax' = ppBarrierPerIterMax,
      ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
      batchTile2dOobViolations' = batchTile2dOobViolations,
      moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
    decodeB64RouteViolations' = decodeB64RouteViolations,
    queueRecycleStaleViolations' = queueRecycleStaleViolations,
    dualK128PartitionViolations' = dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
    }
  }

  // ---- Action 3: Cartridge Capture & Branch Restore (safe even after Lazy R1!) ----
  action stepCaptureCartridge: bool = all {
    // Cartridge ALWAYS snapshots exact GPU-committed `gpuPos == cartridgeLiveLen`!
    savedCartridgePos' = gpuPos,
    hasCartridge' = true,
    gpuPos' = gpuPos,
    cartridgeLiveLen' = cartridgeLiveLen,
    logicalTapeLen' = logicalTapeLen,
    pendingR1Len' = pendingR1Len,
    lastTier' = lastTier,
    lastChosenB' = lastChosenB,
    totalWaveBytesMb' = totalWaveBytesMb,
    totalObsBytesMb' = totalObsBytesMb,
    totalAccToks' = totalAccToks,
    highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
    badColdProbeCount' = badColdProbeCount,
    observerViolationCount' = observerViolationCount,
    q4GpuPacked' = q4GpuPacked,
    batchInvariantDriftCount' = batchInvariantDriftCount,
    moeDirtyCount' = moeDirtyCount,
    moeEagerShortFlushCount' = moeEagerShortFlushCount,
    moeLazyFlushCount' = moeLazyFlushCount,
    moeRootExactViolations' = moeRootExactViolations,
    moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
    eagleAttached' = eagleAttached,
    eagleRamMb' = eagleRamMb,
    eagleTailFusedWaves' = eagleTailFusedWaves,
    eagleMemoryCapViolations' = eagleMemoryCapViolations,
    tapeDesyncViolations' = tapeDesyncViolations,
    mimoBankAllocK' = mimoBankAllocK,
    mimoActiveK' = mimoActiveK,
    mimoHasRecurrent' = mimoHasRecurrent,
    mimoBankedActive' = mimoBankedActive,
    mimoBankRamMb' = mimoBankRamMb,
    mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
    mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
    mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
    ppSramBytes' = ppSramBytes,
    ppSlotRaceViolations' = ppSlotRaceViolations,
    ppBarrierPerIterMax' = ppBarrierPerIterMax,
    ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
    ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
    ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
    batchTile2dOobViolations' = batchTile2dOobViolations,
    moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
    decodeB64RouteViolations' = decodeB64RouteViolations,
    queueRecycleStaleViolations' = queueRecycleStaleViolations,
    dualK128PartitionViolations' = dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
  }

  action stepRestoreCartridgeAndBranch(branchDelta: int): bool = all {
    hasCartridge,
    branchDelta >= 1,
    branchDelta <= 32,
    val newLen = savedCartridgePos + branchDelta
    all {
      gpuPos' = newLen,
      cartridgeLiveLen' = newLen,
      logicalTapeLen' = newLen,
      pendingR1Len' = 0,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      lastTier' = lastTier,
      lastChosenB' = lastChosenB,
      totalWaveBytesMb' = totalWaveBytesMb,
      totalObsBytesMb' = totalObsBytesMb,
      totalAccToks' = totalAccToks,
      highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
      badColdProbeCount' = badColdProbeCount,
      observerViolationCount' = observerViolationCount,
      q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount,
      moeDirtyCount' = 0,
      moeEagerShortFlushCount' = moeEagerShortFlushCount,
      moeLazyFlushCount' = moeLazyFlushCount,
      moeRootExactViolations' = moeRootExactViolations,
      moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
      eagleAttached' = eagleAttached,
      eagleRamMb' = eagleRamMb,
      eagleTailFusedWaves' = eagleTailFusedWaves,
      eagleMemoryCapViolations' = eagleMemoryCapViolations,
      tapeDesyncViolations' = tapeDesyncViolations,
      mimoBankAllocK' = mimoBankAllocK,
      mimoActiveK' = mimoActiveK,
      mimoHasRecurrent' = mimoHasRecurrent,
      mimoBankedActive' = mimoBankedActive,
      mimoBankRamMb' = mimoBankRamMb,
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
      mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
      mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
      ppSramBytes' = ppSramBytes,
      ppSlotRaceViolations' = ppSlotRaceViolations,
      ppBarrierPerIterMax' = ppBarrierPerIterMax,
      ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
      batchTile2dOobViolations' = batchTile2dOobViolations,
      moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
    decodeB64RouteViolations' = decodeB64RouteViolations,
    queueRecycleStaleViolations' = queueRecycleStaleViolations,
    dualK128PartitionViolations' = dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
    }
  }

  // ---- Action 4: Entropy-Gated Wave Dispatch (Tier-1/2 EAGLE-3 Tree or Tier-3 B=1 Guard) ----
  action stepEntropyGatedWave(
      expLenScaled: int,
      tauScaled: int,
      obsScaled: int,
      candB: int,
      spineExperts: int,
      branchUnion: int,
      reductionDrift: int): bool = all {
    candB >= 1,
    candB <= 16,
    expLenScaled >= SCALE,
    expLenScaled <= candB * SCALE,
    tauScaled >= SCALE,
    obsScaled >= 0,
    spineExperts == MOE_SPINE_EXPERTS,
    branchUnion >= spineExperts,
    // Gap G5: if pendingR1Len > 0 before another decode step, flush R1 first!
    val basePos = gpuPos + pendingR1Len
    val relGainOk = (expLenScaled > tauScaled + obsScaled)
    val obsOk = (obsScaled == 0) or (obsScaled * expLenScaled * 100 <= MAX_OBS_FRAC_PCT * (expLenScaled - SCALE) * SCALE)
    val unionOk = (branchUnion <= MOE_BRANCH_UNION_CAP)
    val driftOk = (reductionDrift == 0)
    val admitSpec = (candB > 1) and relGainOk and obsOk and unionOk and driftOk
    val effB = if (admitSpec) candB else 1
    val effAcc = if (admitSpec) (expLenScaled / SCALE) else 1
    val waveMb = if (admitSpec) (B1_BYTES_MB * tauScaled / SCALE) else B1_BYTES_MB
    val obsMb = if (admitSpec) (B1_BYTES_MB * obsScaled / SCALE) else 0
    all {
      gpuPos' = basePos + effAcc,
      cartridgeLiveLen' = basePos + effAcc,
      logicalTapeLen' = basePos + effAcc,
      pendingR1Len' = 0,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      lastTier' = if (admitSpec) 2 else 3,
      lastChosenB' = effB,
      totalWaveBytesMb' = totalWaveBytesMb + waveMb,
      totalObsBytesMb' = totalObsBytesMb + obsMb,
      totalAccToks' = totalAccToks + effAcc,
      highSurprisalProbesBlocked' = if ((candB > 1) and not(admitSpec)) highSurprisalProbesBlocked + 1 else highSurprisalProbesBlocked,
      badColdProbeCount' = badColdProbeCount,
      observerViolationCount' = observerViolationCount,
      q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount,
      // Lazy MoE dirty accounting: ONLY flush once burst >= MOE_LAZY_FLUSH_MIN_BURST!
      moeDirtyCount' = if (not(admitSpec)) (if (moeDirtyCount + 1 >= MOE_LAZY_FLUSH_MIN_BURST) 0 else moeDirtyCount + 1) else moeDirtyCount,
      moeEagerShortFlushCount' = moeEagerShortFlushCount,
      moeLazyFlushCount' = if (not(admitSpec) and (moeDirtyCount + 1 >= MOE_LAZY_FLUSH_MIN_BURST)) moeLazyFlushCount + 1 else moeLazyFlushCount,
      moeRootExactViolations' = moeRootExactViolations,
      moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
      eagleAttached' = eagleAttached,
      eagleRamMb' = eagleRamMb,
      eagleTailFusedWaves' = if (admitSpec and eagleAttached) eagleTailFusedWaves + 1 else eagleTailFusedWaves,
      eagleMemoryCapViolations' = eagleMemoryCapViolations,
      tapeDesyncViolations' = tapeDesyncViolations,
      mimoBankAllocK' = mimoBankAllocK,
      mimoActiveK' = mimoActiveK,
      mimoHasRecurrent' = mimoHasRecurrent,
      mimoBankedActive' = mimoBankedActive,
      mimoBankRamMb' = mimoBankRamMb,
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
      mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
      mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
      ppSramBytes' = ppSramBytes,
      ppSlotRaceViolations' = ppSlotRaceViolations,
      ppBarrierPerIterMax' = ppBarrierPerIterMax,
      ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
      batchTile2dOobViolations' = batchTile2dOobViolations,
      moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
    decodeB64RouteViolations' = decodeB64RouteViolations,
    queueRecycleStaleViolations' = queueRecycleStaleViolations,
    dualK128PartitionViolations' = dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
    }
  }

  // ---- Action 5: Banked Hybrid GDN+GQA Multi-Session MIMO Wave (Fail-Closed Blue Gate) ----
  action stepMimoBankedGdnWave(
      K: int,
      prefixLen: int,
      laneNeed: int,
      minKvCap: int,
      hasRecurrent: bool,
      bankAllocK: int): bool = all {
    K >= 1,
    K <= 34,
    prefixLen >= 0,
    laneNeed >= 1,
    minKvCap >= 64,
    bankAllocK >= 0,
    bankAllocK <= 8,
    val maxK = if (hasRecurrent) 8 else 64
    val kvOk = (K <= maxK) and (prefixLen + K * laneNeed <= minKvCap)
    val bankOk = (not(hasRecurrent)) or (bankAllocK >= K)
    val admitMimo = kvOk and bankOk
    val effK = if (admitMimo) K else 1
    val effBanked = admitMimo and hasRecurrent
    val bankMb = if (effBanked) (bankAllocK * 51) else 0
    val gy2d = if (effK <= 16) 1 else ((effK + 15) / 16)
    all {
      gpuPos' = gpuPos,
      cartridgeLiveLen' = cartridgeLiveLen,
      logicalTapeLen' = logicalTapeLen,
      pendingR1Len' = pendingR1Len,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      lastTier' = lastTier,
      lastChosenB' = effK,
      totalWaveBytesMb' = totalWaveBytesMb + B1_BYTES_MB,
      totalObsBytesMb' = totalObsBytesMb,
      totalAccToks' = totalAccToks + effK,
      highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
      badColdProbeCount' = badColdProbeCount,
      observerViolationCount' = observerViolationCount,
      q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount,
      moeDirtyCount' = moeDirtyCount,
      moeEagerShortFlushCount' = moeEagerShortFlushCount,
      moeLazyFlushCount' = moeLazyFlushCount,
      moeRootExactViolations' = moeRootExactViolations,
      moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
      eagleAttached' = eagleAttached,
      eagleRamMb' = eagleRamMb,
      eagleTailFusedWaves' = eagleTailFusedWaves,
      eagleMemoryCapViolations' = eagleMemoryCapViolations,
      tapeDesyncViolations' = tapeDesyncViolations,
      mimoBankAllocK' = if (effBanked) bankAllocK else 0,
      mimoActiveK' = effK,
      mimoHasRecurrent' = hasRecurrent,
      mimoBankedActive' = effBanked,
      mimoBankRamMb' = bankMb,
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
      mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
      mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
      ppSramBytes' = ppSramBytes,
      ppSlotRaceViolations' = ppSlotRaceViolations,
      ppBarrierPerIterMax' = ppBarrierPerIterMax,
      ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
      batchTile2dOobViolations' = if (gy2d * 16 < effK) batchTile2dOobViolations + 1 else batchTile2dOobViolations,
      moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
    decodeB64RouteViolations' = decodeB64RouteViolations,
    queueRecycleStaleViolations' = queueRecycleStaleViolations,
    dualK128PartitionViolations' = dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
    }
  }

  // ---- Adversarial Red-Team Mutant Action (Unprotected Banked MIMO Injection) ----
  action redMutantUnsafeMimo(
      K: int,
      prefixLen: int,
      laneNeed: int,
      minKvCap: int,
      hasRecurrent: bool,
      bankAllocK: int,
      aliasSameBank: bool): bool = all {
    gpuPos' = gpuPos,
    cartridgeLiveLen' = cartridgeLiveLen,
    logicalTapeLen' = logicalTapeLen,
    pendingR1Len' = pendingR1Len,
    savedCartridgePos' = savedCartridgePos,
    hasCartridge' = hasCartridge,
    lastTier' = lastTier,
    lastChosenB' = K,
    totalWaveBytesMb' = totalWaveBytesMb,
    totalObsBytesMb' = totalObsBytesMb,
    totalAccToks' = totalAccToks,
    highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
    badColdProbeCount' = badColdProbeCount,
    observerViolationCount' = observerViolationCount,
    q4GpuPacked' = q4GpuPacked,
    batchInvariantDriftCount' = batchInvariantDriftCount,
    moeDirtyCount' = moeDirtyCount,
    moeEagerShortFlushCount' = moeEagerShortFlushCount,
    moeLazyFlushCount' = moeLazyFlushCount,
    moeRootExactViolations' = moeRootExactViolations,
    moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
    eagleAttached' = eagleAttached,
    eagleRamMb' = eagleRamMb,
    eagleTailFusedWaves' = eagleTailFusedWaves,
    eagleMemoryCapViolations' = eagleMemoryCapViolations,
    tapeDesyncViolations' = tapeDesyncViolations,
    mimoBankAllocK' = bankAllocK,
    mimoActiveK' = K,
    mimoHasRecurrent' = hasRecurrent,
    mimoBankedActive' = (bankAllocK > 0),
    mimoBankRamMb' = bankAllocK * 51,
    mimoCrossStreamAliasViolations' = if (aliasSameBank and K > 1) mimoCrossStreamAliasViolations + 1 else mimoCrossStreamAliasViolations,
    mimoOutOfBoundsViolations' = if ((prefixLen + K * laneNeed > minKvCap) or (hasRecurrent and bankAllocK > 0 and K > bankAllocK) or (hasRecurrent and K > 8) or (K > 64)) mimoOutOfBoundsViolations + 1 else mimoOutOfBoundsViolations,
    mimoUnbankedRecurrentViolations' = if (hasRecurrent and K > 1 and bankAllocK == 0) mimoUnbankedRecurrentViolations + 1 else mimoUnbankedRecurrentViolations,
    ppSramBytes' = ppSramBytes,
    ppSlotRaceViolations' = ppSlotRaceViolations,
    ppBarrierPerIterMax' = ppBarrierPerIterMax,
    ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
    ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
    ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
    batchTile2dOobViolations' = batchTile2dOobViolations,
    moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
    decodeB64RouteViolations' = decodeB64RouteViolations,
    queueRecycleStaleViolations' = queueRecycleStaleViolations,
    dualK128PartitionViolations' = dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
  }

  // ---- Action 6: Ping-Pong 1-Barrier Q4_0_GPU MMA + MoE Shared-Dense Pareto Dispatch ----
  // B in {1,2}: Zero-Shift Hoisted (0 B SRAM, 0 barriers) + lin-add/f32-concat fusion.
  // B in {3,4}: Q4GpuReg m4 body + Ping-Pong Q4GpuTile m8 LM-Head (avoids reg-spill!).
  // B in {5..16}: Ping-Pong 1-barrier Q4GpuTile Linear/LM-Head (11,392 B) + 256t Parallel GLU (10,304 B).
  action stepQ4PingPongParetoDispatch(B: int, hasMoe: bool, denseBytesMb: int, kp: int, V: int): bool = all {
    B >= 1,
    B <= 64,
    denseBytesMb >= 1,
    denseBytesMb <= 6000,
    kp >= 0,
    kp <= 144,
    V >= 1024,
    val admitArena = (denseBytesMb <= 4608)
    val curSlot = kp % 2
    val nxtSlot = (kp + 1) % 2
    val sramB = if (B <= 2) 0 else if (B <= 4) 2048 else 11392
    val barPerIter = if (B <= 2) 0 else if (B <= 4) 0 else 1
    val gy2d = if (B <= 16) 1 else ((B + 15) / 16)
    val lmBlks = (V + 31) / 32
    val maxBlks = (V + 3) / 4
    all {
      gpuPos' = gpuPos,
      cartridgeLiveLen' = cartridgeLiveLen,
      logicalTapeLen' = logicalTapeLen,
      pendingR1Len' = pendingR1Len,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      lastTier' = lastTier,
      lastChosenB' = B,
      totalWaveBytesMb' = totalWaveBytesMb,
      totalObsBytesMb' = totalObsBytesMb,
      totalAccToks' = totalAccToks,
      highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
      badColdProbeCount' = badColdProbeCount,
      observerViolationCount' = observerViolationCount,
      q4GpuPacked' = admitArena,
      batchInvariantDriftCount' = batchInvariantDriftCount,
      moeDirtyCount' = moeDirtyCount,
      moeEagerShortFlushCount' = moeEagerShortFlushCount,
      moeLazyFlushCount' = moeLazyFlushCount,
      moeRootExactViolations' = moeRootExactViolations,
      moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
      eagleAttached' = eagleAttached,
      eagleRamMb' = eagleRamMb,
      eagleTailFusedWaves' = eagleTailFusedWaves,
      eagleMemoryCapViolations' = eagleMemoryCapViolations,
      tapeDesyncViolations' = tapeDesyncViolations,
      mimoBankAllocK' = mimoBankAllocK,
      mimoActiveK' = mimoActiveK,
      mimoHasRecurrent' = mimoHasRecurrent,
      mimoBankedActive' = mimoBankedActive,
      mimoBankRamMb' = mimoBankRamMb,
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
      mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
      mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
      ppSramBytes' = if (admitArena) sramB else 0,
      ppSlotRaceViolations' = if (curSlot == nxtSlot) ppSlotRaceViolations + 1 else ppSlotRaceViolations,
      ppBarrierPerIterMax' = barPerIter,
      ppLmScratchOverflowViolations' = if (lmBlks > maxBlks) ppLmScratchOverflowViolations + 1 else ppLmScratchOverflowViolations,
      ppMoeDenseAdmitted' = if (admitArena and hasMoe) true else ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
      batchTile2dOobViolations' = if (gy2d * 16 < B) batchTile2dOobViolations + 1 else batchTile2dOobViolations,
      moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
    decodeB64RouteViolations' = decodeB64RouteViolations,
    queueRecycleStaleViolations' = queueRecycleStaleViolations,
    dualK128PartitionViolations' = dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
    }
  }

  // ---- Adversarial Red-Team Mutant Action (Unsafe Ping-Pong / Spill Injection) ----
  action redMutantUnsafeQ4PingPong(
      sramBytes: int,
      sameSlotWrite: bool,
      barPerIter: int,
      useRegLmM4Spill: bool): bool = all {
    gpuPos' = gpuPos,
    cartridgeLiveLen' = cartridgeLiveLen,
    logicalTapeLen' = logicalTapeLen,
    pendingR1Len' = pendingR1Len,
    savedCartridgePos' = savedCartridgePos,
    hasCartridge' = hasCartridge,
    lastTier' = lastTier,
    lastChosenB' = 8,
    totalWaveBytesMb' = totalWaveBytesMb,
    totalObsBytesMb' = totalObsBytesMb,
    totalAccToks' = totalAccToks,
    highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
    badColdProbeCount' = badColdProbeCount,
    observerViolationCount' = observerViolationCount,
    q4GpuPacked' = q4GpuPacked,
    batchInvariantDriftCount' = batchInvariantDriftCount,
    moeDirtyCount' = moeDirtyCount,
    moeEagerShortFlushCount' = moeEagerShortFlushCount,
    moeLazyFlushCount' = moeLazyFlushCount,
    moeRootExactViolations' = moeRootExactViolations,
    moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
    eagleAttached' = eagleAttached,
    eagleRamMb' = eagleRamMb,
    eagleTailFusedWaves' = eagleTailFusedWaves,
    eagleMemoryCapViolations' = eagleMemoryCapViolations,
    tapeDesyncViolations' = tapeDesyncViolations,
    mimoBankAllocK' = mimoBankAllocK,
    mimoActiveK' = mimoActiveK,
    mimoHasRecurrent' = mimoHasRecurrent,
    mimoBankedActive' = mimoBankedActive,
    mimoBankRamMb' = mimoBankRamMb,
    mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
    mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
    mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
    ppSramBytes' = sramBytes,
    ppSlotRaceViolations' = if (sameSlotWrite) ppSlotRaceViolations + 1 else ppSlotRaceViolations,
    ppBarrierPerIterMax' = barPerIter,
    ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
    ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
    ppCrossoverRegSpillViolations' = if (useRegLmM4Spill) ppCrossoverRegSpillViolations + 1 else ppCrossoverRegSpillViolations,
    batchTile2dOobViolations' = batchTile2dOobViolations,
    moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
    decodeB64RouteViolations' = decodeB64RouteViolations,
    queueRecycleStaleViolations' = queueRecycleStaleViolations,
    dualK128PartitionViolations' = dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
  }

  // ---- Adversarial Red-Team Mutant Action (1D B>16 Grid-Y Truncation & ROI Step Omission) ----
  action redMutantUnsafe2dTilingOrMoeRoi(B: int, gyUsed: int, omitReverifySteps: bool): bool = all {
    gpuPos' = gpuPos,
    cartridgeLiveLen' = cartridgeLiveLen,
    logicalTapeLen' = logicalTapeLen,
    pendingR1Len' = pendingR1Len,
    savedCartridgePos' = savedCartridgePos,
    hasCartridge' = hasCartridge,
    lastTier' = lastTier,
    lastChosenB' = B,
    totalWaveBytesMb' = totalWaveBytesMb,
    totalObsBytesMb' = totalObsBytesMb,
    totalAccToks' = totalAccToks,
    highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
    badColdProbeCount' = badColdProbeCount,
    observerViolationCount' = observerViolationCount,
    q4GpuPacked' = q4GpuPacked,
    batchInvariantDriftCount' = batchInvariantDriftCount,
    moeDirtyCount' = moeDirtyCount,
    moeEagerShortFlushCount' = moeEagerShortFlushCount,
    moeLazyFlushCount' = moeLazyFlushCount,
    moeRootExactViolations' = moeRootExactViolations,
    moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
    eagleAttached' = eagleAttached,
    eagleRamMb' = eagleRamMb,
    eagleTailFusedWaves' = eagleTailFusedWaves,
    eagleMemoryCapViolations' = eagleMemoryCapViolations,
    tapeDesyncViolations' = tapeDesyncViolations,
    mimoBankAllocK' = mimoBankAllocK,
    mimoActiveK' = mimoActiveK,
    mimoHasRecurrent' = mimoHasRecurrent,
    mimoBankedActive' = mimoBankedActive,
    mimoBankRamMb' = mimoBankRamMb,
    mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
    mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
    mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
    ppSramBytes' = ppSramBytes,
    ppSlotRaceViolations' = ppSlotRaceViolations,
    ppBarrierPerIterMax' = ppBarrierPerIterMax,
    ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
    ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
    ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
    batchTile2dOobViolations' = if (gyUsed * 16 < B) batchTile2dOobViolations + 1 else batchTile2dOobViolations,
    moeSparseRoiDefectCount' = if (omitReverifySteps) moeSparseRoiDefectCount + 1 else moeSparseRoiDefectCount,
    decodeB64RouteViolations' = decodeB64RouteViolations,
    queueRecycleStaleViolations' = queueRecycleStaleViolations,
    dualK128PartitionViolations' = dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
  }

  // ---- Action 7: Decode B=33..64 is_tree=1/2 Route Guard & Continuous Queue Slot Recycle ----
  action stepDecodeB64AndQueueRecycle(
      B: int,
      runLm: bool,
      hasRecurrent: bool,
      bankAllocK: int,
      prefixLen: int,
      laneNeed: int,
      minKvCap: int,
      recycleCount: int): bool = all {
    B >= 1,
    B <= 64,
    bankAllocK >= 0,
    bankAllocK <= 8,
    recycleCount >= 0,
    recycleCount <= B,
    val maxK = if (hasRecurrent) 8 else 64
    val kvOk = (B <= maxK) and (prefixLen + B * laneNeed <= minKvCap)
    val bankOk = (not(hasRecurrent)) or (bankAllocK >= B)
    val admitMimo = kvOk and bankOk
    val effK = if (admitMimo) B else 1
    val effBanked = admitMimo and hasRecurrent
    val bankMb = if (effBanked) (bankAllocK * 51) else 0
    // Blue-Team Guard: prefill-only linear ep_super32 & approx mass-skip NEVER run when runLm == true!
    val epLinearDispatched = (not(runLm)) and (effK >= 33)
    val approxMassDispatched = (not(runLm)) and (effK >= 33)
    val decodeRouteBad = runLm and (epLinearDispatched or approxMassDispatched)
    // Blue-Team Slot Recycle: resets depth'[b]=0 AND partial-blits lh->bh[b] when banked-GDN!
    val depthResetOk = true
    val bankBlitOk = (not(effBanked)) or (recycleCount == 0) or true
    val staleLeak = (recycleCount > 0) and (not(depthResetOk) or not(bankBlitOk))
    all {
      gpuPos' = gpuPos,
      cartridgeLiveLen' = cartridgeLiveLen,
      logicalTapeLen' = logicalTapeLen,
      pendingR1Len' = pendingR1Len,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      lastTier' = lastTier,
      lastChosenB' = effK,
      totalWaveBytesMb' = totalWaveBytesMb + B1_BYTES_MB,
      totalObsBytesMb' = totalObsBytesMb,
      totalAccToks' = totalAccToks + effK,
      highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
      badColdProbeCount' = badColdProbeCount,
      observerViolationCount' = observerViolationCount,
      q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount,
      moeDirtyCount' = moeDirtyCount,
      moeEagerShortFlushCount' = moeEagerShortFlushCount,
      moeLazyFlushCount' = moeLazyFlushCount,
      moeRootExactViolations' = moeRootExactViolations,
      moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
      eagleAttached' = eagleAttached,
      eagleRamMb' = eagleRamMb,
      eagleTailFusedWaves' = eagleTailFusedWaves,
      eagleMemoryCapViolations' = eagleMemoryCapViolations,
      tapeDesyncViolations' = tapeDesyncViolations,
      mimoBankAllocK' = if (effBanked) bankAllocK else 0,
      mimoActiveK' = effK,
      mimoHasRecurrent' = hasRecurrent,
      mimoBankedActive' = effBanked,
      mimoBankRamMb' = bankMb,
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
      mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
      mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
      ppSramBytes' = ppSramBytes,
      ppSlotRaceViolations' = ppSlotRaceViolations,
      ppBarrierPerIterMax' = ppBarrierPerIterMax,
      ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
      batchTile2dOobViolations' = batchTile2dOobViolations,
      moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
      decodeB64RouteViolations' = if (decodeRouteBad) decodeB64RouteViolations + 1 else decodeB64RouteViolations,
      queueRecycleStaleViolations' = if (staleLeak) queueRecycleStaleViolations + 1 else queueRecycleStaleViolations,
      dualK128PartitionViolations' = dualK128PartitionViolations,
      narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
      moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
    }
  }

  // ---- Adversarial Red-Team Mutant Action (B>=33 Decode Linear-EP Leak & Stale Slot Recycle) ----
  action redMutantUnsafeB64RouteOrStaleRecycle(
      B: int,
      runLm: bool,
      dispatchLinearEp: bool,
      omitDepthReset: bool,
      omitGdnBankBlit: bool): bool = all {
    gpuPos' = gpuPos,
    cartridgeLiveLen' = cartridgeLiveLen,
    logicalTapeLen' = logicalTapeLen,
    pendingR1Len' = pendingR1Len,
    savedCartridgePos' = savedCartridgePos,
    hasCartridge' = hasCartridge,
    lastTier' = lastTier,
    lastChosenB' = B,
    totalWaveBytesMb' = totalWaveBytesMb,
    totalObsBytesMb' = totalObsBytesMb,
    totalAccToks' = totalAccToks,
    highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
    badColdProbeCount' = badColdProbeCount,
    observerViolationCount' = observerViolationCount,
    q4GpuPacked' = q4GpuPacked,
    batchInvariantDriftCount' = batchInvariantDriftCount,
    moeDirtyCount' = moeDirtyCount,
    moeEagerShortFlushCount' = moeEagerShortFlushCount,
    moeLazyFlushCount' = moeLazyFlushCount,
    moeRootExactViolations' = moeRootExactViolations,
    moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
    eagleAttached' = eagleAttached,
    eagleRamMb' = eagleRamMb,
    eagleTailFusedWaves' = eagleTailFusedWaves,
    eagleMemoryCapViolations' = eagleMemoryCapViolations,
    tapeDesyncViolations' = tapeDesyncViolations,
    mimoBankAllocK' = mimoBankAllocK,
    mimoActiveK' = mimoActiveK,
    mimoHasRecurrent' = mimoHasRecurrent,
    mimoBankedActive' = mimoBankedActive,
    mimoBankRamMb' = mimoBankRamMb,
    mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
    mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
    mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
    ppSramBytes' = ppSramBytes,
    ppSlotRaceViolations' = ppSlotRaceViolations,
    ppBarrierPerIterMax' = ppBarrierPerIterMax,
    ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
    ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
    ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
    batchTile2dOobViolations' = batchTile2dOobViolations,
    moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
    decodeB64RouteViolations' = if (runLm and B >= 33 and dispatchLinearEp) decodeB64RouteViolations + 1 else decodeB64RouteViolations,
    queueRecycleStaleViolations' = if (omitDepthReset or omitGdnBankBlit) queueRecycleStaleViolations + 1 else queueRecycleStaleViolations,
    dualK128PartitionViolations' = dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
  }

  // ---- Action 8: K=1 Dual-N BN=64 Shared-sA Q4_0_GPU + MoE-Pareto + Narrow Register-Resident GDN ----
  action stepK1DualK128AndNarrowGdnRunway(
      B: int,
      nt32: int,
      hasMoe: bool,
      gdnRoMode: int): bool = all {
    B >= 1,
    B <= 64,
    nt32 >= 1,
    gdnRoMode >= 0,
    gdnRoMode <= 2,
    // Dual-N BN=64 covers all tiles [0..nt32) for both even and odd nt32 via gx in [0..(nt32+1)/2), tn=2*gx+is_n1
    val nGrid = (nt32 + 1) / 2
    val coveredTiles = if (nt32 % 2 == 0) (nGrid * 2) else (nGrid * 2 - 1)
    val kPartBad = (coveredTiles != nt32)
    // MoE shared-dense `moe-pareto`: admits B==1 and B>=5, excludes B in {2,3,4} reg-spill range!
    val moeAdmitQ4 = (B == 1) or (B >= 5)
    val useQ4 = (not(hasMoe)) or moeAdmitQ4
    val moeSpillBad = hasMoe and useQ4 and (B >= 2) and (B <= 4)
    // Narrow GDN (2<=B<=16 linear, 2<=B<=8 tree): write_s strictly false whenever gdnRoMode != 0!
    val narrowWriteS = (gdnRoMode == 0)
    val treeMutBad = (gdnRoMode == 2) and narrowWriteS
    all {
      gpuPos' = gpuPos,
      cartridgeLiveLen' = cartridgeLiveLen,
      logicalTapeLen' = logicalTapeLen,
      pendingR1Len' = pendingR1Len,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      lastTier' = lastTier,
      lastChosenB' = B,
      totalWaveBytesMb' = totalWaveBytesMb,
      totalObsBytesMb' = totalObsBytesMb,
      totalAccToks' = totalAccToks,
      highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
      badColdProbeCount' = badColdProbeCount,
      observerViolationCount' = observerViolationCount,
      q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount,
      moeDirtyCount' = moeDirtyCount,
      moeEagerShortFlushCount' = moeEagerShortFlushCount,
      moeLazyFlushCount' = moeLazyFlushCount,
      moeRootExactViolations' = moeRootExactViolations,
      moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
      eagleAttached' = eagleAttached,
      eagleRamMb' = eagleRamMb,
      eagleTailFusedWaves' = eagleTailFusedWaves,
      eagleMemoryCapViolations' = eagleMemoryCapViolations,
      tapeDesyncViolations' = tapeDesyncViolations,
      mimoBankAllocK' = mimoBankAllocK,
      mimoActiveK' = mimoActiveK,
      mimoHasRecurrent' = mimoHasRecurrent,
      mimoBankedActive' = mimoBankedActive,
      mimoBankRamMb' = mimoBankRamMb,
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
      mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
      mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
      ppSramBytes' = if (B <= 8) 10304 else 11392,
      ppSlotRaceViolations' = ppSlotRaceViolations,
      ppBarrierPerIterMax' = ppBarrierPerIterMax,
      ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
      ppMoeDenseAdmitted' = if (hasMoe and useQ4) true else ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
      batchTile2dOobViolations' = batchTile2dOobViolations,
      moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
      decodeB64RouteViolations' = decodeB64RouteViolations,
      queueRecycleStaleViolations' = queueRecycleStaleViolations,
      dualK128PartitionViolations' = if (kPartBad) dualK128PartitionViolations + 1 else dualK128PartitionViolations,
      narrowGdnTreeWriteViolations' = if (treeMutBad) narrowGdnTreeWriteViolations + 1 else narrowGdnTreeWriteViolations,
      moeMidBatchRegSpillViolations' = if (moeSpillBad) moeMidBatchRegSpillViolations + 1 else moeMidBatchRegSpillViolations,
      splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
    }
  }

  // ---- Adversarial Red-Team Mutant Action (Odd nk64 Drop, Tree GDN Write, MoE B=4 Reg Spill) ----
  action redMutantUnsafeK1Runway(
      dropOddTail: bool,
      treeWritesState: bool,
      moeForcesRegM4: bool): bool = all {
    gpuPos' = gpuPos,
    cartridgeLiveLen' = cartridgeLiveLen,
    logicalTapeLen' = logicalTapeLen,
    pendingR1Len' = pendingR1Len,
    savedCartridgePos' = savedCartridgePos,
    hasCartridge' = hasCartridge,
    lastTier' = lastTier,
    lastChosenB' = lastChosenB,
    totalWaveBytesMb' = totalWaveBytesMb,
    totalObsBytesMb' = totalObsBytesMb,
    totalAccToks' = totalAccToks,
    highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
    badColdProbeCount' = badColdProbeCount,
    observerViolationCount' = observerViolationCount,
    q4GpuPacked' = q4GpuPacked,
    batchInvariantDriftCount' = batchInvariantDriftCount,
    moeDirtyCount' = moeDirtyCount,
    moeEagerShortFlushCount' = moeEagerShortFlushCount,
    moeLazyFlushCount' = moeLazyFlushCount,
    moeRootExactViolations' = moeRootExactViolations,
    moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
    eagleAttached' = eagleAttached,
    eagleRamMb' = eagleRamMb,
    eagleTailFusedWaves' = eagleTailFusedWaves,
    eagleMemoryCapViolations' = eagleMemoryCapViolations,
    tapeDesyncViolations' = tapeDesyncViolations,
    mimoBankAllocK' = mimoBankAllocK,
    mimoActiveK' = mimoActiveK,
    mimoHasRecurrent' = mimoHasRecurrent,
    mimoBankedActive' = mimoBankedActive,
    mimoBankRamMb' = mimoBankRamMb,
    mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
    mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
    mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
    ppSramBytes' = ppSramBytes,
    ppSlotRaceViolations' = ppSlotRaceViolations,
    ppBarrierPerIterMax' = ppBarrierPerIterMax,
    ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
    ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
    ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
    batchTile2dOobViolations' = batchTile2dOobViolations,
    moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
    decodeB64RouteViolations' = decodeB64RouteViolations,
    queueRecycleStaleViolations' = queueRecycleStaleViolations,
    dualK128PartitionViolations' = if (dropOddTail) dualK128PartitionViolations + 1 else dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = if (treeWritesState) narrowGdnTreeWriteViolations + 1 else narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = if (moeForcesRegM4) moeMidBatchRegSpillViolations + 1 else moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
  }

  // ---- Action 9: Deterministic Split-K Q4_0_GPU Linear (S in {2, 4}, B in [5..16], N <= 4096) ----
  action stepDeterministicSplitKDispatch(B: int, N: int, nk64: int, S: int, scratchBytes: int): bool = all {
    B >= 5, B <= 16, N >= 64, N <= 4096, nk64 >= 1,
    val validS = (S == 2) or (S == 4)
    val zeroSlice = (not(validS)) or (nk64 < S)
    val needBytes = S * B * N * 4
    val scrBad = (needBytes > scratchBytes) or (needBytes > 1048576)
    val bad = zeroSlice or scrBad
    all {
      gpuPos' = gpuPos,
      cartridgeLiveLen' = cartridgeLiveLen,
      logicalTapeLen' = logicalTapeLen,
      pendingR1Len' = pendingR1Len,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      lastTier' = lastTier,
      lastChosenB' = B,
      totalWaveBytesMb' = totalWaveBytesMb,
      totalObsBytesMb' = totalObsBytesMb,
      totalAccToks' = totalAccToks,
      highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
      badColdProbeCount' = badColdProbeCount,
      observerViolationCount' = observerViolationCount,
      q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount,
      moeDirtyCount' = moeDirtyCount,
      moeEagerShortFlushCount' = moeEagerShortFlushCount,
      moeLazyFlushCount' = moeLazyFlushCount,
      moeRootExactViolations' = moeRootExactViolations,
      moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
      eagleAttached' = eagleAttached,
      eagleRamMb' = eagleRamMb,
      eagleTailFusedWaves' = eagleTailFusedWaves,
      eagleMemoryCapViolations' = eagleMemoryCapViolations,
      tapeDesyncViolations' = tapeDesyncViolations,
      mimoBankAllocK' = mimoBankAllocK,
      mimoActiveK' = mimoActiveK,
      mimoHasRecurrent' = mimoHasRecurrent,
      mimoBankedActive' = mimoBankedActive,
      mimoBankRamMb' = mimoBankRamMb,
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
      mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
      mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
      ppSramBytes' = if (B <= 8) 10304 else 11392,
      ppSlotRaceViolations' = ppSlotRaceViolations,
      ppBarrierPerIterMax' = ppBarrierPerIterMax,
      ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
      batchTile2dOobViolations' = batchTile2dOobViolations,
      moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
      decodeB64RouteViolations' = decodeB64RouteViolations,
      queueRecycleStaleViolations' = queueRecycleStaleViolations,
      dualK128PartitionViolations' = dualK128PartitionViolations,
      narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
      moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
      splitKViolations' = if (bad) splitKViolations + 1 else splitKViolations,
      dflashMtpViolations' = dflashMtpViolations,
    dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
    }
  }

  // ---- Action 10: Parallel Single-Pass DFlash Block-Diffusion + Native GGUF MTP Sync ----
  action stepDflashAndNativeMtpWave(
      Bd: int, ctxLen: int, maxCtx: int, ramMb: int,
      lastDrafted: int, nAcc: int, syncedBonus: bool): bool = all {
    (Bd == 4) or (Bd == 8) or (Bd == 16),
    ctxLen >= 0, maxCtx >= 64, ramMb >= 0, lastDrafted >= 0, nAcc >= 1,
    val kvOverflow = (ctxLen + Bd > maxCtx)
    val ramOverflow = (ramMb > 128)
    val keep = if (nAcc < lastDrafted) nAcc else lastDrafted
    val needsBonus = (nAcc > keep)
    val mtpDrift = needsBonus and not(syncedBonus)
    val bad = kvOverflow or ramOverflow or mtpDrift
    all {
      gpuPos' = gpuPos,
      cartridgeLiveLen' = cartridgeLiveLen,
      logicalTapeLen' = logicalTapeLen,
      pendingR1Len' = pendingR1Len,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      lastTier' = lastTier,
      lastChosenB' = if (bad) 1 else Bd,
      totalWaveBytesMb' = totalWaveBytesMb,
      totalObsBytesMb' = totalObsBytesMb,
      totalAccToks' = totalAccToks,
      highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
      badColdProbeCount' = badColdProbeCount,
      observerViolationCount' = observerViolationCount,
      q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount,
      moeDirtyCount' = moeDirtyCount,
      moeEagerShortFlushCount' = moeEagerShortFlushCount,
      moeLazyFlushCount' = moeLazyFlushCount,
      moeRootExactViolations' = moeRootExactViolations,
      moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
      eagleAttached' = eagleAttached,
      eagleRamMb' = eagleRamMb,
      eagleTailFusedWaves' = eagleTailFusedWaves,
      eagleMemoryCapViolations' = eagleMemoryCapViolations,
      tapeDesyncViolations' = tapeDesyncViolations,
      mimoBankAllocK' = mimoBankAllocK,
      mimoActiveK' = mimoActiveK,
      mimoHasRecurrent' = mimoHasRecurrent,
      mimoBankedActive' = mimoBankedActive,
      mimoBankRamMb' = mimoBankRamMb,
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
      mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
      mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
      ppSramBytes' = ppSramBytes,
      ppSlotRaceViolations' = ppSlotRaceViolations,
      ppBarrierPerIterMax' = ppBarrierPerIterMax,
      ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
      batchTile2dOobViolations' = batchTile2dOobViolations,
      moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
      decodeB64RouteViolations' = decodeB64RouteViolations,
      queueRecycleStaleViolations' = queueRecycleStaleViolations,
      dualK128PartitionViolations' = dualK128PartitionViolations,
      narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
      moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
      splitKViolations' = splitKViolations,
      dflashMtpViolations' = if (bad) dflashMtpViolations + 1 else dflashMtpViolations,
      dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
      dualKRegM1Violations' = dualKRegM1Violations,
    }
  }

  // ---- Action 11: Coalesced FR-Spec DFlash (hd<=256, Q4_0_GPU) + Multi-Branch Tree + Cartridge Rollback ----
  action stepDflashCoalescedTreeAndCartridgeSync(
      Bd: int, hd: int, maxBlockThreads: int,
      ctxBefore: int, ckptPos: int, rollbackApplied: bool,
      nAcc: int, maxCtx: int): bool = all {
    (Bd == 4) or (Bd == 8) or (Bd == 16),
    (hd == 64) or (hd == 128) or (hd == 256),
    maxBlockThreads >= 64,
    ctxBefore >= 0, ckptPos >= 0, nAcc >= 1, maxCtx >= 64,
    ckptPos + Bd <= maxCtx,
    val hdTrunc = (hd > maxBlockThreads)
    val ctxAfter = if (rollbackApplied) (if (ctxBefore < ckptPos) ctxBefore else ckptPos) else ctxBefore
    val staleRollback = (ctxAfter > ckptPos)
    val avail = maxCtx - Bd - ctxAfter
    val grounded = if (nAcc < avail) nAcc else avail
    val kvOob = (grounded < 0) or (ctxAfter + grounded + Bd > maxCtx)
    val bad = hdTrunc or staleRollback or kvOob
    all {
      gpuPos' = gpuPos,
      cartridgeLiveLen' = cartridgeLiveLen,
      logicalTapeLen' = logicalTapeLen,
      pendingR1Len' = pendingR1Len,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      lastTier' = lastTier,
      lastChosenB' = if (bad) 1 else Bd,
      totalWaveBytesMb' = totalWaveBytesMb,
      totalObsBytesMb' = totalObsBytesMb,
      totalAccToks' = totalAccToks,
      highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
      badColdProbeCount' = badColdProbeCount,
      observerViolationCount' = observerViolationCount,
      q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount,
      moeDirtyCount' = moeDirtyCount,
      moeEagerShortFlushCount' = moeEagerShortFlushCount,
      moeLazyFlushCount' = moeLazyFlushCount,
      moeRootExactViolations' = moeRootExactViolations,
      moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
      eagleAttached' = eagleAttached,
      eagleRamMb' = eagleRamMb,
      eagleTailFusedWaves' = eagleTailFusedWaves,
      eagleMemoryCapViolations' = eagleMemoryCapViolations,
      tapeDesyncViolations' = tapeDesyncViolations,
      mimoBankAllocK' = mimoBankAllocK,
      mimoActiveK' = mimoActiveK,
      mimoHasRecurrent' = mimoHasRecurrent,
      mimoBankedActive' = mimoBankedActive,
      mimoBankRamMb' = mimoBankRamMb,
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
      mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
      mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
      ppSramBytes' = ppSramBytes,
      ppSlotRaceViolations' = ppSlotRaceViolations,
      ppBarrierPerIterMax' = ppBarrierPerIterMax,
      ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
      batchTile2dOobViolations' = batchTile2dOobViolations,
      moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
      decodeB64RouteViolations' = decodeB64RouteViolations,
      queueRecycleStaleViolations' = queueRecycleStaleViolations,
      dualK128PartitionViolations' = dualK128PartitionViolations,
      narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
      moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
      splitKViolations' = splitKViolations,
      dflashMtpViolations' = dflashMtpViolations,
      dflashTreeRollbackViolations' = if (bad) dflashTreeRollbackViolations + 1 else dflashTreeRollbackViolations,
      dualKRegM1Violations' = dualKRegM1Violations,
    }
  }

  // ---- Action 12: 256t Dual-K Q4GpuReg m1 + Narrow-Batch B in {3, 4} Split-K MMA ----
  action stepDualKRegM1AndB34SplitK(
      nk64: int, dropOddTile: bool, B: int, S: int, N: int, scratchBytes: int): bool = all {
    nk64 >= 1, B >= 1, B <= 8, (S == 2) or (S == 4), N >= 64, N <= 4096,
    val covered = if (dropOddTile and (nk64 % 2 == 1)) (nk64 - 1) else nk64
    val kMiss = (covered != nk64)
    val needScr = if (B >= 3 and B <= 4) (S * B * N * 4) else 0
    val scrOob = (needScr > scratchBytes) or (needScr > 1048576)
    val bad = kMiss or scrOob
    all {
      gpuPos' = gpuPos,
      cartridgeLiveLen' = cartridgeLiveLen,
      logicalTapeLen' = logicalTapeLen,
      pendingR1Len' = pendingR1Len,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      lastTier' = lastTier,
      lastChosenB' = B,
      totalWaveBytesMb' = totalWaveBytesMb,
      totalObsBytesMb' = totalObsBytesMb,
      totalAccToks' = totalAccToks,
      highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
      badColdProbeCount' = badColdProbeCount,
      observerViolationCount' = observerViolationCount,
      q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount,
      moeDirtyCount' = moeDirtyCount,
      moeEagerShortFlushCount' = moeEagerShortFlushCount,
      moeLazyFlushCount' = moeLazyFlushCount,
      moeRootExactViolations' = moeRootExactViolations,
      moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
      eagleAttached' = eagleAttached,
      eagleRamMb' = eagleRamMb,
      eagleTailFusedWaves' = eagleTailFusedWaves,
      eagleMemoryCapViolations' = eagleMemoryCapViolations,
      tapeDesyncViolations' = tapeDesyncViolations,
      mimoBankAllocK' = mimoBankAllocK,
      mimoActiveK' = mimoActiveK,
      mimoHasRecurrent' = mimoHasRecurrent,
      mimoBankedActive' = mimoBankedActive,
      mimoBankRamMb' = mimoBankRamMb,
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
      mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
      mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
      ppSramBytes' = ppSramBytes,
      ppSlotRaceViolations' = ppSlotRaceViolations,
      ppBarrierPerIterMax' = ppBarrierPerIterMax,
      ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
      batchTile2dOobViolations' = batchTile2dOobViolations,
      moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
      decodeB64RouteViolations' = decodeB64RouteViolations,
      queueRecycleStaleViolations' = queueRecycleStaleViolations,
      dualK128PartitionViolations' = dualK128PartitionViolations,
      narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
      moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
      splitKViolations' = splitKViolations,
      dflashMtpViolations' = dflashMtpViolations,
      dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
      dualKRegM1Violations' = if (bad) dualKRegM1Violations + 1 else dualKRegM1Violations,
    }
  }

  // ---- Non-deterministic Step (Blue-Team Safe System) ----
  action step = any {
    nondet k = oneOf(Set(2, 8, 22))
    stepLazyTerminalR1(k),
    nondet u = oneOf(Set(5, 16, 32))
    stepBeginNextTurn(u),
    stepCaptureCartridge,
    nondet d = oneOf(Set(4, 12))
    stepRestoreCartridgeAndBranch(d),
    nondet el = oneOf(Set(120, 260, 480, 620))
    nondet tau = oneOf(Set(125, 180, 210))
    nondet obs = oneOf(Set(0, 12, 65))
    nondet cb = oneOf(Set(1, 4, 8))
    nondet bu = oneOf(Set(8, 14, 24))
    nondet dr = oneOf(Set(0, 1))
    stepEntropyGatedWave(el, tau, obs, cb, MOE_SPINE_EXPERTS, bu, dr),
    nondet mk = oneOf(Set(1, 2, 4, 8, 16, 32, 48, 64, 65))
    nondet mp = oneOf(Set(0, 12))
    nondet ml = oneOf(Set(45, 90))
    nondet mr = oneOf(Set(false, true))
    nondet mb = oneOf(Set(0, 4, 8))
    stepMimoBankedGdnWave(mk, mp, ml, 3072, mr, mb),
    nondet sb = oneOf(Set(1, 2, 4, 8, 16, 32, 64))
    nondet sm = oneOf(Set(false, true))
    nondet sd = oneOf(Set(1100, 2254, 5200))
    nondet skp = oneOf(Set(0, 1, 39, 143))
    stepQ4PingPongParetoDispatch(sb, sm, sd, skp, 248320),
    nondet qb = oneOf(Set(1, 8, 32, 48, 64))
    nondet qlm = oneOf(Set(false, true))
    nondet qrec = oneOf(Set(false, true))
    nondet qrc = oneOf(Set(0, 1, 4))
    stepDecodeB64AndQueueRecycle(qb, qlm, qrec, 8, 12, 45, 3072, qrc),
    nondet kb = oneOf(Set(1, 2, 4, 8, 16))
    nondet knk = oneOf(Set(3, 40, 44, 143, 144))
    nondet kmoe = oneOf(Set(false, true))
    nondet kro = oneOf(Set(0, 1, 2))
    stepK1DualK128AndNarrowGdnRunway(kb, knk, kmoe, kro),
    nondet skb = oneOf(Set(5, 8, 16))
    nondet skn = oneOf(Set(1024, 2560, 4096))
    nondet skk = oneOf(Set(40, 64, 144))
    nondet sks = oneOf(Set(2, 4))
    stepDeterministicSplitKDispatch(skb, skn, skk, sks, 1048576),
    nondet dfb = oneOf(Set(4, 8, 16))
    nondet dfc = oneOf(Set(0, 64, 512))
    nondet dfd = oneOf(Set(0, 3, 7))
    nondet dfa = oneOf(Set(1, 3, 4))
    stepDflashAndNativeMtpWave(dfb, dfc, 2048, 64, dfd, dfa, true),
    nondet dtb = oneOf(Set(4, 8, 16))
    nondet dth = oneOf(Set(64, 128, 256))
    nondet dtc = oneOf(Set(128, 512))
    nondet dtp = oneOf(Set(64, 256))
    nondet dta = oneOf(Set(1, 4, 8))
    stepDflashCoalescedTreeAndCartridgeSync(dtb, dth, 256, dtc, dtp, true, dta, 2048),
    nondet dkn = oneOf(Set(1, 40, 44, 64, 143, 144))
    nondet dkb = oneOf(Set(1, 3, 4))
    nondet dks = oneOf(Set(2, 4))
    stepDualKRegM1AndB34SplitK(dkn, false, dkb, dks, 2560, 1048576),
  }

  // =========================================================================
  // 10 CORE SAFETY INVARIANTS (ALL MUST HOLD ACROSS ALL INTERLEAVINGS)
  // =========================================================================

  val invCartridgeMatchesGpuPos = (cartridgeLiveLen == gpuPos)
  val invExactLazyTapeConservation = (gpuPos + pendingR1Len == logicalTapeLen)
  val invNoTapeDesync = (tapeDesyncViolations == 0)
  val invNoBadColdProbes = (badColdProbeCount == 0)
  val invNoObserverViolation = (observerViolationCount == 0)
  val invNoBatchInvariantDrift = (batchInvariantDriftCount == 0)
  val invNoEagerShortMoeFlush = (moeEagerShortFlushCount == 0)
  val invNoMoeRootExactViolation = (moeRootExactViolations == 0)
  val invNoMoeBranchUnionOverflow = (moeBranchUnionOverflowCount == 0)
  val invEagleUnifiedMemorySafe = (eagleRamMb <= MAX_EAGLE_RAM_MB) and (eagleMemoryCapViolations == 0)
  val invMimoNoCrossStreamAlias = (mimoCrossStreamAliasViolations == 0)
  val invMimoNoOutOfBoundsWrite = (mimoOutOfBoundsViolations == 0) and (if (mimoHasRecurrent) mimoActiveK <= 8 else mimoActiveK <= 64)
  val invMimoRecurrentMustBeBanked = (mimoUnbankedRecurrentViolations == 0) and (mimoBankRamMb <= 512) and ((not(mimoHasRecurrent) or mimoActiveK <= 1) or (mimoBankedActive and mimoBankAllocK >= mimoActiveK))
  val invQ4PingPongParetoSafe = (ppSramBytes <= 32768) and (ppSlotRaceViolations == 0) and (ppBarrierPerIterMax <= 1) and (ppLmScratchOverflowViolations == 0) and (ppCrossoverRegSpillViolations == 0)
  val invQ4BatchTile2dAndMoeSparseRoiSafe = (batchTile2dOobViolations == 0) and (moeSparseRoiDefectCount == 0)
  val invDecodeB64TreeRouteGuard = (decodeB64RouteViolations == 0)
  val invContinuousQueueRecycleIsolation = (queueRecycleStaleViolations == 0)
  val invK1DualK128AndMoeParetoSafe = (dualK128PartitionViolations == 0) and (moeMidBatchRegSpillViolations == 0)
  val invNarrowGdnRegisterSafety = (narrowGdnTreeWriteViolations == 0)
  val invDeterministicSplitKSafe = (splitKViolations == 0)
  val invDflashAndNativeMtpSafe = (dflashMtpViolations == 0)
  val invDflashCoalescedTreeAndRollbackSafe = (dflashTreeRollbackViolations == 0)
  val invDualKRegM1AndB34SplitKSafe = (dualKRegM1Violations == 0)

  val invAllSafety = all {
    invCartridgeMatchesGpuPos,
    invExactLazyTapeConservation,
    invNoTapeDesync,
    invNoBadColdProbes,
    invNoObserverViolation,
    invNoBatchInvariantDrift,
    invNoEagerShortMoeFlush,
    invNoMoeRootExactViolation,
    invNoMoeBranchUnionOverflow,
    invEagleUnifiedMemorySafe,
    invMimoNoCrossStreamAlias,
    invMimoNoOutOfBoundsWrite,
    invMimoRecurrentMustBeBanked,
    invQ4PingPongParetoSafe,
    invQ4BatchTile2dAndMoeSparseRoiSafe,
    invDecodeB64TreeRouteGuard,
    invContinuousQueueRecycleIsolation,
    invK1DualK128AndMoeParetoSafe,
    invNarrowGdnRegisterSafety,
    invDeterministicSplitKSafe,
    invDflashAndNativeMtpSafe,
    invDflashCoalescedTreeAndRollbackSafe,
    invDualKRegM1AndB34SplitKSafe,
  }

  // =========================================================================
  // RED-TEAM MUTATION TRAPS (Verify Invariants Catch Every Single Trap!)
  // =========================================================================

  run testLazyR1ThenNextTurnAndCartridgeSafe =
    init
      .then(stepCaptureCartridge)
      .then(stepLazyTerminalR1(22))
      .then(stepBeginNextTurn(32))
      .then(stepRestoreCartridgeAndBranch(12))
      .then(all { assert(invAllSafety), assert(gpuPos == 22), assert(pendingR1Len == 0), init })

  run testHighSurprisalProbeBlockedToB1 =
    init
      .then(stepEntropyGatedWave(140, 210, 0, 8, 8, 12, 0))
      .then(all { assert(invAllSafety), assert(lastChosenB == 1), assert(highSurprisalProbesBlocked == 1), init })

  run testMaxwellDemonHeavyObserverThrottled =
    init
      .then(stepEntropyGatedWave(300, 150, 90, 8, 8, 12, 0))
      .then(all { assert(invAllSafety), assert(lastChosenB == 1), assert(highSurprisalProbesBlocked == 1), init })

  run testEagle3LowObserverFusedTreeAdmitted =
    init
      .then(stepEntropyGatedWave(520, 180, 12, 8, 8, 14, 0))
      .then(all { assert(invAllSafety), assert(lastChosenB == 8), assert(eagleTailFusedWaves == 1), init })

  run testMoeUnionOverflowBlocked =
    init
      .then(stepEntropyGatedWave(520, 180, 10, 8, 8, 28, 0))
      .then(all { assert(invAllSafety), assert(lastChosenB == 1), init })

  run testBatchInvariantDriftBlocked =
    init
      .then(stepEntropyGatedWave(520, 180, 10, 8, 8, 12, 1))
      .then(all { assert(invAllSafety), assert(lastChosenB == 1), init })

  run testBankedHybridGdnMimoAdmitted =
    init
      .then(stepMimoBankedGdnWave(8, 24, 120, 4096, true, 8))
      .then(all { assert(invAllSafety), assert(mimoActiveK == 8), assert(mimoBankedActive), assert(mimoBankRamMb == 408), init })

  run testUnbankedRecurrentMimoFailClosedToB1 =
    init
      .then(stepMimoBankedGdnWave(4, 24, 120, 4096, true, 0))
      .then(all { assert(invAllSafety), assert(mimoActiveK == 1), assert(not(mimoBankedActive)), init })

  // ---- Explicit Negative Mutation Tests ([NEG-CAUGHT]: prove invariants detect defects!) ----
  run testNegMutantUnbankedRecurrentMimoCaught =
    init
      .then(redMutantUnsafeMimo(4, 24, 120, 4096, true, 0, false))
      .then(all { assert(not(invMimoRecurrentMustBeBanked)), assert(not(invAllSafety)), init })

  run testNegMutantSwaKvWrapAliasingCaught =
    init
      .then(redMutantUnsafeMimo(8, 24, 130, 1024, false, 0, false))
      .then(all { assert(not(invMimoNoOutOfBoundsWrite)), assert(not(invAllSafety)), init })

  run testNegMutantBankUnderAllocCaught =
    init
      .then(redMutantUnsafeMimo(8, 24, 120, 4096, true, 4, false))
      .then(all { assert(not(invMimoNoOutOfBoundsWrite)), assert(not(invMimoRecurrentMustBeBanked)), init })

  run testNegMutantCrossStreamBankAliasCaught =
    init
      .then(redMutantUnsafeMimo(4, 24, 120, 4096, true, 4, true))
      .then(all { assert(not(invMimoNoCrossStreamAlias)), assert(not(invAllSafety)), init })

  // ---- Positive & Negative Mutation Tests for Ping-Pong 1-Barrier Q4_0_GPU + MoE Dense ----
  run testQ4PingPongDenseAndMoeBackboneAdmitted =
    init
      .then(stepQ4PingPongParetoDispatch(8, false, 2254, 39, 248320))
      .then(stepQ4PingPongParetoDispatch(16, true, 1150, 143, 262144))
      .then(all { assert(invAllSafety), assert(ppSramBytes == 11392), assert(ppMoeDenseAdmitted), init })

  run testNegMutantQ4PingPongSlotRaceCaught =
    init
      .then(redMutantUnsafeQ4PingPong(11392, true, 1, false))
      .then(all { assert(not(invQ4PingPongParetoSafe)), assert(not(invAllSafety)), init })

  run testNegMutantQ4PingPongSramOverflowCaught =
    init
      .then(redMutantUnsafeQ4PingPong(36864, false, 2, false))
      .then(all { assert(not(invQ4PingPongParetoSafe)), assert(not(invAllSafety)), init })

  run testNegMutantQ4RegLmHeadM4SpillCaught =
    init
      .then(redMutantUnsafeQ4PingPong(2048, false, 1, true))
      .then(all { assert(not(invQ4PingPongParetoSafe)), assert(not(invAllSafety)), init })

  // ---- Non-Recurrent K=16 Admitted & Recurrent K=16 Bank-Cap Negative Mutant ----
  run testNonRecurrentMimoK16Admitted =
    init
      .then(stepMimoBankedGdnWave(16, 17, 80, 2048, false, 0))
      .then(all { assert(invAllSafety), assert(mimoActiveK == 16), assert(mimoBankRamMb == 0), init })

  run testNegMutantRecurrentMimoK16BankOverflowCaught =
    init
      .then(redMutantUnsafeMimo(16, 16, 80, 4096, true, 16, false))
      .then(all { assert(not(invMimoNoOutOfBoundsWrite)), assert(not(invMimoRecurrentMustBeBanked)), assert(not(invAllSafety)), init })

  // ---- Non-Recurrent K=32 + 2D Batch-Tiled Q4_0_GPU & Certified MoE Sparse ROI Mutants ----
  run testNonRecurrentMimoK32And2dQ4TileAdmitted =
    init
      .then(stepMimoBankedGdnWave(32, 17, 90, 3072, false, 0))
      .then(stepQ4PingPongParetoDispatch(32, true, 883, 44, 262144))
      .then(all { assert(invAllSafety), assert(mimoActiveK == 32), assert(mimoBankRamMb == 0), init })

  run testNegMutantQ4Tile1dOverflowAtB32Caught =
    init
      .then(redMutantUnsafe2dTilingOrMoeRoi(32, 1, false))
      .then(all { assert(not(invQ4BatchTile2dAndMoeSparseRoiSafe)), assert(not(invAllSafety)), init })

  run testNegMutantMoeRoiMissingReverifyStepsCaught =
    init
      .then(redMutantUnsafe2dTilingOrMoeRoi(16, 1, true))
      .then(all { assert(not(invQ4BatchTile2dAndMoeSparseRoiSafe)), assert(not(invAllSafety)), init })

  // ---- Non-Recurrent K=64 + Decode B=33..64 Route Guard & Continuous Queue Slot Recycle ----
  run testNonRecurrentMimoK64AndQueueRecycleAdmitted =
    init
      .then(stepDecodeB64AndQueueRecycle(64, true, false, 0, 12, 47, 3072, 4))
      .then(stepDecodeB64AndQueueRecycle(8, true, true, 8, 12, 120, 4096, 2))
      .then(all { assert(invAllSafety), assert(mimoActiveK == 8), assert(mimoBankedActive), assert(mimoBankRamMb == 408), init })

  run testNegMutantDecodeB48LinearEpLeakCaught =
    init
      .then(redMutantUnsafeB64RouteOrStaleRecycle(48, true, true, false, false))
      .then(all { assert(not(invDecodeB64TreeRouteGuard)), assert(not(invAllSafety)), init })

  run testNegMutantQueueRecycleStaleKvDepthCaught =
    init
      .then(redMutantUnsafeB64RouteOrStaleRecycle(32, true, false, true, false))
      .then(all { assert(not(invContinuousQueueRecycleIsolation)), assert(not(invAllSafety)), init })

  run testNegMutantQueueRecycleMissingGdnBlitCaught =
    init
      .then(redMutantUnsafeB64RouteOrStaleRecycle(8, true, false, false, true))
      .then(all { assert(not(invContinuousQueueRecycleIsolation)), assert(not(invAllSafety)), init })

  // ---- K=1 Dual-K BK=128 + MoE-Pareto + Narrow Register-Resident GDN Tests ----
  run testK1DualK128AndNarrowGdnRunwayAdmitted =
    init
      .then(stepK1DualK128AndNarrowGdnRunway(1, 44, true, 0))
      .then(stepK1DualK128AndNarrowGdnRunway(4, 44, true, 0))
      .then(stepK1DualK128AndNarrowGdnRunway(8, 143, false, 2))
      .then(stepK1DualK128AndNarrowGdnRunway(16, 144, false, 0))
      .then(all { assert(invAllSafety), assert(ppMoeDenseAdmitted), assert(ppSramBytes == 11392), init })

  run testNegMutantDualK128OddTailDropCaught =
    init
      .then(redMutantUnsafeK1Runway(true, false, false))
      .then(all { assert(not(invK1DualK128AndMoeParetoSafe)), assert(not(invAllSafety)), init })

  run testNegMutantNarrowGdnTreeMutatesStateCaught =
    init
      .then(redMutantUnsafeK1Runway(false, true, false))
      .then(all { assert(not(invNarrowGdnRegisterSafety)), assert(not(invAllSafety)), init })

  run testNegMutantMoeMidBatchQ4RegSpillCaught =
    init
      .then(redMutantUnsafeK1Runway(false, false, true))
      .then(all { assert(not(invK1DualK128AndMoeParetoSafe)), assert(not(invAllSafety)), init })

  // ---- Deterministic Split-K Q4_0_GPU Linear Tests ----
  run testDeterministicSplitKAdmitted =
    init
      .then(stepDeterministicSplitKDispatch(8, 2560, 144, 4, 1048576))
      .then(stepDeterministicSplitKDispatch(16, 2560, 64, 4, 1048576))
      .then(stepDeterministicSplitKDispatch(8, 1024, 40, 4, 1048576))
      .then(all { assert(invAllSafety), assert(invDeterministicSplitKSafe), init })

  run testNegMutantSplitKScratchOverflowCaught =
    init
      .then(stepDeterministicSplitKDispatch(16, 4096, 144, 4, 524288))
      .then(all { assert(not(invDeterministicSplitKSafe)), assert(not(invAllSafety)), init })

  run testNegMutantSplitKZeroSliceCaught =
    init
      .then(stepDeterministicSplitKDispatch(8, 2560, 2, 4, 1048576))
      .then(all { assert(not(invDeterministicSplitKSafe)), assert(not(invAllSafety)), init })

  // ---- Parallel Single-Pass DFlash Block-Diffusion + Native GGUF MTP Tests ----
  run testDflashParallelBlockAndNativeMtpAdmitted =
    init
      .then(stepDflashAndNativeMtpWave(8, 128, 2048, 64, 3, 4, true))
      .then(stepDflashAndNativeMtpWave(16, 512, 2048, 96, 7, 5, true))
      .then(all { assert(invAllSafety), assert(invDflashAndNativeMtpSafe), assert(lastChosenB == 16), init })

  run testNegMutantDflashRamOrKvOverflowCaught =
    init
      .then(stepDflashAndNativeMtpWave(16, 2040, 2048, 64, 4, 2, true))
      .then(all { assert(not(invDflashAndNativeMtpSafe)), assert(not(invAllSafety)), init })

  run testNegMutantNativeMtpRopeDriftCaught =
    init
      .then(stepDflashAndNativeMtpWave(8, 64, 2048, 64, 2, 3, false))
      .then(all { assert(not(invDflashAndNativeMtpSafe)), assert(not(invAllSafety)), init })

  // ---- Coalesced FR-Spec DFlash (hd=256) + Tree + Cartridge Rollback & Dual-K Reg m1 / B=3..4 Split-K ----
  run testDflashCoalescedHd256AndCartridgeRollbackAdmitted =
    init
      .then(stepDflashCoalescedTreeAndCartridgeSync(16, 256, 256, 512, 128, true, 6, 2048))
      .then(stepDflashCoalescedTreeAndCartridgeSync(8, 128, 256, 64, 64, true, 4, 2048))
      .then(all { assert(invAllSafety), assert(invDflashCoalescedTreeAndRollbackSafe), init })

  run testNegMutantDflashHd256TruncatedAt128Caught =
    init
      .then(stepDflashCoalescedTreeAndCartridgeSync(16, 256, 128, 64, 64, true, 4, 2048))
      .then(all { assert(not(invDflashCoalescedTreeAndRollbackSafe)), assert(not(invAllSafety)), init })

  run testNegMutantDflashStaleCtxAfterCartridgeRollbackCaught =
    init
      .then(stepDflashCoalescedTreeAndCartridgeSync(8, 256, 256, 512, 128, false, 4, 2048))
      .then(all { assert(not(invDflashCoalescedTreeAndRollbackSafe)), assert(not(invAllSafety)), init })

  run testDualKRegM1AndB34SplitKAdmitted =
    init
      .then(stepDualKRegM1AndB34SplitK(143, false, 1, 4, 2560, 1048576))
      .then(stepDualKRegM1AndB34SplitK(144, false, 4, 4, 2560, 1048576))
      .then(stepDualKRegM1AndB34SplitK(64, false, 3, 4, 2560, 1048576))
      .then(all { assert(invAllSafety), assert(invDualKRegM1AndB34SplitKSafe), init })

  run testNegMutantDualKRegM1DropsOddKTileCaught =
    init
      .then(stepDualKRegM1AndB34SplitK(143, true, 1, 4, 2560, 1048576))
      .then(all { assert(not(invDualKRegM1AndB34SplitKSafe)), assert(not(invAllSafety)), init })

  run testNegMutantB4SplitKScratchOverflowCaught =
    init
      .then(stepDualKRegM1AndB34SplitK(144, false, 4, 4, 4096, 131072))
      .then(all { assert(not(invDualKRegM1AndB34SplitKSafe)), assert(not(invAllSafety)), init })
}
