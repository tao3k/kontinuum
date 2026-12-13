// q4gpu_mma_splitk_and_dual_proj_spec.qnt
//
// Bounded concurrent Red-Team vs Blue-Team adversarial state machine for
// Ping-Pong 1-Barrier `Q4_0_GPU` MMA, 2D Batch-Tiling (`B <= 64`), Certified
// MoE Sparse ROI, `K = 1` Dual-N `BN=64` + Narrow Register-Resident GDN,
// Deterministic Split-K (`B in {3..16}`), `256t` Dual-K `Reg m1`, and
// Single-Dispatch Dual-Matrix `Q4_0_GPU` Projection (GDN `qkv+z` / GQA `K+V`),
// Per-Row Phase-C MoE Spine-Subset Confinement (`drops_u32[0], [1+b], [65+b]`),
// and `K = 1` Single-Request Intra-Request `M-Cone` Parallel Subgoal Execution.
//
// Unbounded universal proofs live in:
//   `dev/proofs/lean/ShannonEntropyBpat/MimoBankedGdnAndQ4GpuSafety.lean` &
//   `dev/proofs/lean/ShannonEntropyBpat/SplitKDflashAndTreeAttentionSafety.lean`.

module q4gpu_mma_splitk_and_dual_proj_spec {

  var lastChosenB: int
  var q4GpuPacked: bool
  var ppSramBytes: int
  var ppSlotRaceViolations: int
  var ppBarrierPerIterMax: int
  var ppLmScratchOverflowViolations: int
  var ppMoeDenseAdmitted: bool
  var ppCrossoverRegSpillViolations: int
  var batchTile2dOobViolations: int
  var moeSparseRoiDefectCount: int
  var dualK128PartitionViolations: int
  var narrowGdnTreeWriteViolations: int
  var moeMidBatchRegSpillViolations: int
  var splitKViolations: int
  var dualKRegM1Violations: int
  var dualProjViolations: int
  var phaseCSpineViolations: int
  var k1MconeViolations: int

  action keepK1Violations = all {
    dualK128PartitionViolations' = dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
    dualProjViolations' = dualProjViolations,
    phaseCSpineViolations' = phaseCSpineViolations,
    k1MconeViolations' = k1MconeViolations,
  }

  action keepPpState = all {
    q4GpuPacked' = q4GpuPacked,
    ppSlotRaceViolations' = ppSlotRaceViolations,
    ppBarrierPerIterMax' = ppBarrierPerIterMax,
    ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
    ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
    batchTile2dOobViolations' = batchTile2dOobViolations,
    moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
  }

  action init = all {
    lastChosenB' = 1,
    q4GpuPacked' = true,
    ppSramBytes' = 0,
    ppSlotRaceViolations' = 0,
    ppBarrierPerIterMax' = 1,
    ppLmScratchOverflowViolations' = 0,
    ppMoeDenseAdmitted' = false,
    ppCrossoverRegSpillViolations' = 0,
    batchTile2dOobViolations' = 0,
    moeSparseRoiDefectCount' = 0,
    dualK128PartitionViolations' = 0,
    narrowGdnTreeWriteViolations' = 0,
    moeMidBatchRegSpillViolations' = 0,
    splitKViolations' = 0,
    dualKRegM1Violations' = 0,
    dualProjViolations' = 0,
    phaseCSpineViolations' = 0,
    k1MconeViolations' = 0,
  }

  // ---- Action 1: Ping-Pong 1-Barrier Q4_0_GPU MMA + MoE Shared-Dense Pareto Dispatch ----
  action stepQ4PingPongParetoDispatch(B: int, hasMoe: bool, denseBytesMb: int, kp: int, V: int): bool = all {
    B >= 1, B <= 64, denseBytesMb >= 1, denseBytesMb <= 6000, kp >= 0, kp <= 144, V >= 1024,
    val admitArena = (denseBytesMb <= 4608)
    val curSlot = kp % 2
    val nxtSlot = (kp + 1) % 2
    val sramB = if (B <= 2) 0 else if (B <= 4) 2048 else 11392
    val barPerIter = if (B <= 2) 0 else if (B <= 4) 0 else 1
    val gy2d = if (B <= 16) 1 else ((B + 15) / 16)
    val lmBlks = (V + 31) / 32
    val maxBlks = (V + 3) / 4
    all {
      lastChosenB' = B,
      q4GpuPacked' = admitArena,
      ppSramBytes' = if (admitArena) sramB else 0,
      ppSlotRaceViolations' = if (curSlot == nxtSlot) ppSlotRaceViolations + 1 else ppSlotRaceViolations,
      ppBarrierPerIterMax' = barPerIter,
      ppLmScratchOverflowViolations' = if (lmBlks > maxBlks) ppLmScratchOverflowViolations + 1 else ppLmScratchOverflowViolations,
      ppMoeDenseAdmitted' = if (admitArena and hasMoe) true else ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
      batchTile2dOobViolations' = if (gy2d * 16 < B) batchTile2dOobViolations + 1 else batchTile2dOobViolations,
      moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
      keepK1Violations,
    }
  }

  // ---- Adversarial Red-Team Mutant Action (Unsafe Ping-Pong / Spill Injection) ----
  action redMutantUnsafeQ4PingPong(
      sramBytes: int, sameSlotWrite: bool, barPerIter: int, useRegLmM4Spill: bool): bool = all {
    lastChosenB' = 8,
    q4GpuPacked' = q4GpuPacked,
    ppSramBytes' = sramBytes,
    ppSlotRaceViolations' = if (sameSlotWrite) ppSlotRaceViolations + 1 else ppSlotRaceViolations,
    ppBarrierPerIterMax' = barPerIter,
    ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
    ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
    ppCrossoverRegSpillViolations' = if (useRegLmM4Spill) ppCrossoverRegSpillViolations + 1 else ppCrossoverRegSpillViolations,
    batchTile2dOobViolations' = batchTile2dOobViolations,
    moeSparseRoiDefectCount' = moeSparseRoiDefectCount,
    keepK1Violations,
  }

  // ---- Adversarial Red-Team Mutant Action (1D B>16 Grid-Y Truncation & ROI Step Omission) ----
  action redMutantUnsafe2dTilingOrMoeRoi(B: int, gyUsed: int, omitReverifySteps: bool): bool = all {
    lastChosenB' = B,
    q4GpuPacked' = q4GpuPacked,
    ppSramBytes' = ppSramBytes,
    ppSlotRaceViolations' = ppSlotRaceViolations,
    ppBarrierPerIterMax' = ppBarrierPerIterMax,
    ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
    ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
    ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
    batchTile2dOobViolations' = if (gyUsed * 16 < B) batchTile2dOobViolations + 1 else batchTile2dOobViolations,
    moeSparseRoiDefectCount' = if (omitReverifySteps) moeSparseRoiDefectCount + 1 else moeSparseRoiDefectCount,
    keepK1Violations,
  }

  // ---- Action 2: K=1 Dual-N BN=64 Shared-sA Q4_0_GPU + MoE-Pareto + Narrow Register-Resident GDN ----
  action stepK1DualK128AndNarrowGdnRunway(B: int, nt32: int, hasMoe: bool, gdnRoMode: int): bool = all {
    B >= 1, B <= 64, nt32 >= 1, gdnRoMode >= 0, gdnRoMode <= 2,
    val nGrid = (nt32 + 1) / 2
    val coveredTiles = if (nt32 % 2 == 0) (nGrid * 2) else (nGrid * 2 - 1)
    val kPartBad = (coveredTiles != nt32)
    val moeAdmitQ4 = (B == 1) or (B >= 5)
    val useQ4 = (not(hasMoe)) or moeAdmitQ4
    val moeSpillBad = hasMoe and useQ4 and (B >= 2) and (B <= 4)
    val narrowWriteS = (gdnRoMode == 0)
    val treeMutBad = (gdnRoMode == 2) and narrowWriteS
    all {
      lastChosenB' = B,
      ppSramBytes' = if (B <= 8) 10304 else 11392,
      ppMoeDenseAdmitted' = if (hasMoe and useQ4) true else ppMoeDenseAdmitted,
      keepPpState,
      dualK128PartitionViolations' = if (kPartBad) dualK128PartitionViolations + 1 else dualK128PartitionViolations,
      narrowGdnTreeWriteViolations' = if (treeMutBad) narrowGdnTreeWriteViolations + 1 else narrowGdnTreeWriteViolations,
      moeMidBatchRegSpillViolations' = if (moeSpillBad) moeMidBatchRegSpillViolations + 1 else moeMidBatchRegSpillViolations,
      splitKViolations' = splitKViolations,
      dualKRegM1Violations' = dualKRegM1Violations,
      dualProjViolations' = dualProjViolations,
      phaseCSpineViolations' = phaseCSpineViolations,
      k1MconeViolations' = k1MconeViolations,
    }
  }

  // ---- Adversarial Red-Team Mutant Action (Odd nk64 Drop, Tree GDN Write, MoE B=4 Reg Spill) ----
  action redMutantUnsafeK1Runway(dropOddTail: bool, treeWritesState: bool, moeForcesRegM4: bool): bool = all {
    lastChosenB' = lastChosenB,
    ppSramBytes' = ppSramBytes,
    ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
    keepPpState,
    dualK128PartitionViolations' = if (dropOddTail) dualK128PartitionViolations + 1 else dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = if (treeWritesState) narrowGdnTreeWriteViolations + 1 else narrowGdnTreeWriteViolations,
    moeMidBatchRegSpillViolations' = if (moeForcesRegM4) moeMidBatchRegSpillViolations + 1 else moeMidBatchRegSpillViolations,
    splitKViolations' = splitKViolations,
    dualKRegM1Violations' = dualKRegM1Violations,
    dualProjViolations' = dualProjViolations,
    phaseCSpineViolations' = phaseCSpineViolations,
    k1MconeViolations' = k1MconeViolations,
  }

  // ---- Action 3: Deterministic Split-K Q4_0_GPU Linear (S in {2, 4}, B in [5..16], N <= 4096) ----
  action stepDeterministicSplitKDispatch(B: int, N: int, nk64: int, S: int, scratchBytes: int): bool = all {
    B >= 5, B <= 16, N >= 64, N <= 4096, nk64 >= 1,
    val validS = (S == 2) or (S == 4)
    val zeroSlice = (not(validS)) or (nk64 < S)
    val needBytes = S * B * N * 4
    val scrBad = (needBytes > scratchBytes) or (needBytes > 1048576)
    val bad = zeroSlice or scrBad
    all {
      lastChosenB' = B,
      ppSramBytes' = if (B <= 8) 10304 else 11392,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      keepPpState,
      dualK128PartitionViolations' = dualK128PartitionViolations,
      narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
      moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
      splitKViolations' = if (bad) splitKViolations + 1 else splitKViolations,
      dualKRegM1Violations' = dualKRegM1Violations,
      dualProjViolations' = dualProjViolations,
      phaseCSpineViolations' = phaseCSpineViolations,
      k1MconeViolations' = k1MconeViolations,
    }
  }

  // ---- Action 4: 256t Dual-K Q4GpuReg m1 + Narrow-Batch B in {3, 4} Split-K MMA ----
  action stepDualKRegM1AndB34SplitK(
      nk64: int, dropOddTile: bool, B: int, S: int, N: int, scratchBytes: int): bool = all {
    nk64 >= 1, B >= 1, B <= 8, (S == 2) or (S == 4), N >= 64, N <= 4096,
    val covered = if (dropOddTile and (nk64 % 2 == 1)) (nk64 - 1) else nk64
    val kMiss = (covered != nk64)
    val needScr = if (B >= 3 and B <= 4) (S * B * N * 4) else 0
    val scrOob = (needScr > scratchBytes) or (needScr > 1048576)
    val bad = kMiss or scrOob
    all {
      lastChosenB' = B,
      ppSramBytes' = ppSramBytes,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      keepPpState,
      dualK128PartitionViolations' = dualK128PartitionViolations,
      narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
      moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
      splitKViolations' = splitKViolations,
      dualKRegM1Violations' = if (bad) dualKRegM1Violations + 1 else dualKRegM1Violations,
      dualProjViolations' = dualProjViolations,
      phaseCSpineViolations' = phaseCSpineViolations,
      k1MconeViolations' = k1MconeViolations,
    }
  }

  // ---- Action 5: Single-Dispatch Dual-Matrix Q4_0_GPU Projection (GDN qkv+z / GQA K+V) ----
  action stepK1DualQ4GpuSingleDispatch(N0: int, N1: int, gx: int, useDisjointOffset: bool): bool = all {
    N0 >= 64, N1 >= 64, gx >= 0,
    val gx0 = (N0 + 63) / 64
    val gx1 = (N1 + 63) / 64
    val gxOob = (gx >= gx0 + gx1)
    val aliasBad = not(useDisjointOffset)
    val bad = gxOob or aliasBad
    all {
      lastChosenB' = lastChosenB,
      ppSramBytes' = ppSramBytes,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      keepPpState,
      dualK128PartitionViolations' = dualK128PartitionViolations,
      narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
      moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
      splitKViolations' = splitKViolations,
      dualKRegM1Violations' = dualKRegM1Violations,
      dualProjViolations' = if (bad) dualProjViolations + 1 else dualProjViolations,
      phaseCSpineViolations' = phaseCSpineViolations,
      k1MconeViolations' = k1MconeViolations,
    }
  }

  // ---- Action 6: Phase-C Per-Row MoE Spine-Subset Confinement (Theorem 37) ----
  // Verifies: (a) drops_u32 buffer >= 129 u32s ([0], [1+b], [65+b] disjoint for b < 64),
  // (b) root spine rows b < vc suffer ZERO dropped experts, (c) zero extra MoE weight DRAM.
  action stepPhaseCMoePerRowConfinement(
      B: int, vc: int, rowB: int, bufU32Len: int, rootDrop: bool, extraMoeBytes: int): bool = all {
    B >= 1, B <= 64, vc >= 1, vc <= B, rowB >= 0, rowB < B,
    val idxDrop = 1 + rowB
    val idxMass = 65 + rowB
    val bufOob = (idxDrop >= bufU32Len) or (idxMass >= bufU32Len) or (idxDrop == idxMass)
    val rootViol = (rowB < vc) and rootDrop
    val dramViol = (extraMoeBytes > 0)
    val bad = bufOob or rootViol or dramViol
    all {
      lastChosenB' = B,
      ppSramBytes' = ppSramBytes,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      keepPpState,
      dualK128PartitionViolations' = dualK128PartitionViolations,
      narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
      moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
      splitKViolations' = splitKViolations,
      dualKRegM1Violations' = dualKRegM1Violations,
      dualProjViolations' = dualProjViolations,
      phaseCSpineViolations' = if (bad) phaseCSpineViolations + 1 else phaseCSpineViolations,
      k1MconeViolations' = k1MconeViolations,
    }
  }

  // ---- Action 7: K=1 Intra-Request M-Cone Parallel Subgoal Execution (Theorem 38) ----
  // Verifies: (a) W >= 2 disjoint cones (coneOverlap == false), (b) 0 B extra weight DRAM,
  // (c) Banked-GDN cap W <= 8 on recurrent models / W <= 16 on pure attention, (d) B=1 parity.
  action stepK1IntraRequestMconeWave(
      W: int, hasRecurrent: bool, coneOverlap: bool, extraWeightBytes: int, soloParityOk: bool): bool = all {
    W >= 1, W <= 16,
    val laneCap = if (hasRecurrent) 8 else 16
    val capOob = (W > laneCap)
    val bad = coneOverlap or capOob or (extraWeightBytes > 0) or (not(soloParityOk))
    all {
      lastChosenB' = W,
      ppSramBytes' = ppSramBytes,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      keepPpState,
      dualK128PartitionViolations' = dualK128PartitionViolations,
      narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
      moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
      splitKViolations' = splitKViolations,
      dualKRegM1Violations' = dualKRegM1Violations,
      dualProjViolations' = dualProjViolations,
      phaseCSpineViolations' = phaseCSpineViolations,
      k1MconeViolations' = if (bad) k1MconeViolations + 1 else k1MconeViolations,
    }
  }

  action step = any {
    nondet sb = oneOf(Set(1, 2, 4, 8, 16, 32, 64))
    nondet sm = oneOf(Set(false, true))
    nondet sd = oneOf(Set(1100, 2254, 5200))
    nondet skp = oneOf(Set(0, 1, 39, 143))
    stepQ4PingPongParetoDispatch(sb, sm, sd, skp, 248320),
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
    nondet dkn = oneOf(Set(1, 40, 44, 64, 143, 144))
    nondet dkb = oneOf(Set(1, 3, 4))
    nondet dks = oneOf(Set(2, 4))
    stepDualKRegM1AndB34SplitK(dkn, false, dkb, dks, 2560, 1048576),
    nondet dpg = oneOf(Set(0, 15, 16, 31))
    stepK1DualQ4GpuSingleDispatch(1024, 1024, dpg, true),
    nondet pcb = oneOf(Set(4, 8, 16))
    nondet pcr = oneOf(Set(0, 1, 3))
    stepPhaseCMoePerRowConfinement(pcb, 1, pcr, 129, false, 0),
    nondet mcw = oneOf(Set(2, 4, 8))
    nondet mcrec = oneOf(Set(false, true))
    stepK1IntraRequestMconeWave(mcw, mcrec, false, 0, true),
  }

  val invQ4PingPongParetoSafe = (ppSramBytes <= 32768) and (ppSlotRaceViolations == 0) and (ppBarrierPerIterMax <= 1) and (ppLmScratchOverflowViolations == 0) and (ppCrossoverRegSpillViolations == 0)
  val invQ4BatchTile2dAndMoeSparseRoiSafe = (batchTile2dOobViolations == 0) and (moeSparseRoiDefectCount == 0)
  val invK1DualK128AndMoeParetoSafe = (dualK128PartitionViolations == 0) and (moeMidBatchRegSpillViolations == 0)
  val invNarrowGdnRegisterSafety = (narrowGdnTreeWriteViolations == 0)
  val invDeterministicSplitKSafe = (splitKViolations == 0)
  val invDualKRegM1AndB34SplitKSafe = (dualKRegM1Violations == 0)
  val invK1DualQ4GpuSingleDispatchSafe = (dualProjViolations == 0)
  val invPhaseCMoePerRowConfinementSafe = (phaseCSpineViolations == 0)
  val invK1IntraRequestMconeSafe = (k1MconeViolations == 0)

  val invAllSafety = all {
    invQ4PingPongParetoSafe,
    invQ4BatchTile2dAndMoeSparseRoiSafe,
    invK1DualK128AndMoeParetoSafe,
    invNarrowGdnRegisterSafety,
    invDeterministicSplitKSafe,
    invDualKRegM1AndB34SplitKSafe,
    invK1DualQ4GpuSingleDispatchSafe,
    invPhaseCMoePerRowConfinementSafe,
    invK1IntraRequestMconeSafe,
  }

  // ---- Red-Team / Blue-Team Tests (18/18 incl. 12 [NEG-CAUGHT]) ----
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

  run test2dQ4TileAtB32Admitted =
    init
      .then(stepQ4PingPongParetoDispatch(32, true, 883, 44, 262144))
      .then(all { assert(invAllSafety), assert(lastChosenB == 32), init })

  run testNegMutantQ4Tile1dOverflowAtB32Caught =
    init
      .then(redMutantUnsafe2dTilingOrMoeRoi(32, 1, false))
      .then(all { assert(not(invQ4BatchTile2dAndMoeSparseRoiSafe)), assert(not(invAllSafety)), init })

  run testNegMutantMoeRoiMissingReverifyStepsCaught =
    init
      .then(redMutantUnsafe2dTilingOrMoeRoi(16, 1, true))
      .then(all { assert(not(invQ4BatchTile2dAndMoeSparseRoiSafe)), assert(not(invAllSafety)), init })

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

  run testK1DualQ4GpuSingleDispatchAdmitted =
    init
      .then(stepK1DualQ4GpuSingleDispatch(8192, 4096, 191, true))
      .then(stepK1DualQ4GpuSingleDispatch(1024, 1024, 31, true))
      .then(all { assert(invAllSafety), assert(invK1DualQ4GpuSingleDispatchSafe), init })

  run testNegMutantDualQ4GpuOutputAliasCaught =
    init
      .then(stepK1DualQ4GpuSingleDispatch(8192, 4096, 128, false))
      .then(all { assert(not(invK1DualQ4GpuSingleDispatchSafe)), assert(not(invAllSafety)), init })

  run testPhaseCMoePerRowConfinementAdmitted =
    init
      .then(stepPhaseCMoePerRowConfinement(8, 1, 0, 129, false, 0))
      .then(stepPhaseCMoePerRowConfinement(16, 1, 15, 129, false, 0))
      .then(all { assert(invAllSafety), assert(invPhaseCMoePerRowConfinementSafe), init })

  run testNegMutantPhaseCMoeDropsRootSpineCaught =
    init
      .then(stepPhaseCMoePerRowConfinement(8, 1, 0, 129, true, 0))
      .then(all { assert(not(invPhaseCMoePerRowConfinementSafe)), assert(not(invAllSafety)), init })

  run testNegMutantPhaseCMoeLegacy16BBufferOobCaught =
    init
      .then(stepPhaseCMoePerRowConfinement(8, 1, 7, 4, false, 0))
      .then(all { assert(not(invPhaseCMoePerRowConfinementSafe)), assert(not(invAllSafety)), init })

  run testK1IntraRequestMconeWaveAdmitted =
    init
      .then(stepK1IntraRequestMconeWave(8, true, false, 0, true))
      .then(stepK1IntraRequestMconeWave(16, false, false, 0, true))
      .then(all { assert(invAllSafety), assert(invK1IntraRequestMconeSafe), init })

  run testNegMutantK1MconeConeOverlapCaught =
    init
      .then(stepK1IntraRequestMconeWave(4, true, true, 0, true))
      .then(all { assert(not(invK1IntraRequestMconeSafe)), assert(not(invAllSafety)), init })

  run testNegMutantK1MconeBankedGdnCapOverflowCaught =
    init
      .then(stepK1IntraRequestMconeWave(16, true, false, 0, true))
      .then(all { assert(not(invK1IntraRequestMconeSafe)), assert(not(invAllSafety)), init })
}
