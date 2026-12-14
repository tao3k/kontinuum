// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/Q4GpuMmaSplitKDualProjSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module q4gpu_mma_splitk_and_dual_proj_base {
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
  var spineConfineViolations: int
  var k1MconeViolations: int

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
    spineConfineViolations' = 0,
    k1MconeViolations' = 0,
  }

  action stepQ4PingPongParetoDispatch(B: int, hasMoe: bool, denseBytesMb: int, kp: int, V: int): bool = all {
    (B >= 1),
    (B <= 64),
    (denseBytesMb >= 1),
    (denseBytesMb <= 6000),
    (kp >= 0),
    (kp <= 144),
    (V >= 1024),
    val admitArena = (denseBytesMb <= 4608)
    val curSlot = (kp % 2)
    val nxtSlot = ((kp + 1) % 2)
    val sramB = (if ((B <= 2)) 0 else (if ((B <= 4)) 2048 else 11392))
    val barPerIter = (if ((B <= 4)) 0 else 1)
    val gy2d = (if ((B <= 16)) 1 else ((B + 15) / 16))
    val lmBlks = ((V + 31) / 32)
    val maxBlks = ((V + 3) / 4)
    all {
      lastChosenB' = B,
      q4GpuPacked' = admitArena,
      ppSramBytes' = (if (admitArena) sramB else 0),
      ppSlotRaceViolations' = (if ((curSlot == nxtSlot)) (ppSlotRaceViolations + 1) else ppSlotRaceViolations),
      ppBarrierPerIterMax' = barPerIter,
      ppLmScratchOverflowViolations' = (if ((lmBlks > maxBlks)) (ppLmScratchOverflowViolations + 1) else ppLmScratchOverflowViolations),
      ppMoeDenseAdmitted' = (if ((admitArena and hasMoe)) true else ppMoeDenseAdmitted),
      batchTile2dOobViolations' = (if (((gy2d * 16) < B)) (batchTile2dOobViolations + 1) else batchTile2dOobViolations),
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations, moeSparseRoiDefectCount' = moeSparseRoiDefectCount, dualK128PartitionViolations' = dualK128PartitionViolations, narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations, moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations, splitKViolations' = splitKViolations,
      dualKRegM1Violations' = dualKRegM1Violations, dualProjViolations' = dualProjViolations, spineConfineViolations' = spineConfineViolations, k1MconeViolations' = k1MconeViolations,
    },
  }

  action redMutantUnsafeQ4PingPong(sramBytes: int, sameSlotWrite: bool, barPerIter: int, useRegLmM4Spill: bool): bool = all {
    lastChosenB' = 8,
    ppSramBytes' = sramBytes,
    ppSlotRaceViolations' = (if (sameSlotWrite) (ppSlotRaceViolations + 1) else ppSlotRaceViolations),
    ppBarrierPerIterMax' = barPerIter,
    ppCrossoverRegSpillViolations' = (if (useRegLmM4Spill) (ppCrossoverRegSpillViolations + 1) else ppCrossoverRegSpillViolations),
    q4GpuPacked' = q4GpuPacked, ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations, ppMoeDenseAdmitted' = ppMoeDenseAdmitted, batchTile2dOobViolations' = batchTile2dOobViolations, moeSparseRoiDefectCount' = moeSparseRoiDefectCount, dualK128PartitionViolations' = dualK128PartitionViolations,
    narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations, moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations, splitKViolations' = splitKViolations, dualKRegM1Violations' = dualKRegM1Violations, dualProjViolations' = dualProjViolations, spineConfineViolations' = spineConfineViolations,
    k1MconeViolations' = k1MconeViolations,
  }

  action redMutantUnsafe2dTilingOrMoeRoi(B: int, gyUsed: int, omitReverifySteps: bool): bool = all {
    lastChosenB' = B,
    batchTile2dOobViolations' = (if (((gyUsed * 16) < B)) (batchTile2dOobViolations + 1) else batchTile2dOobViolations),
    moeSparseRoiDefectCount' = (if (omitReverifySteps) (moeSparseRoiDefectCount + 1) else moeSparseRoiDefectCount),
    q4GpuPacked' = q4GpuPacked, ppSramBytes' = ppSramBytes, ppSlotRaceViolations' = ppSlotRaceViolations, ppBarrierPerIterMax' = ppBarrierPerIterMax, ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations, ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
    ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations, dualK128PartitionViolations' = dualK128PartitionViolations, narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations, moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations, splitKViolations' = splitKViolations, dualKRegM1Violations' = dualKRegM1Violations,
    dualProjViolations' = dualProjViolations, spineConfineViolations' = spineConfineViolations, k1MconeViolations' = k1MconeViolations,
  }

  action stepK1DualK128AndNarrowGdnRunway(B: int, nt32: int, hasMoe: bool, gdnRoMode: int): bool = all {
    (B >= 1),
    (B <= 64),
    (nt32 >= 1),
    (gdnRoMode >= 0),
    (gdnRoMode <= 2),
    val nGrid = ((nt32 + 1) / 2)
    val coveredTiles = (if (((nt32 % 2) == 0)) (nGrid * 2) else ((nGrid * 2) - 1))
    val kPartBad = (coveredTiles != nt32)
    val moeAdmitQ4 = ((B == 1) or (B >= 5))
    val useQ4 = (not(hasMoe) or moeAdmitQ4)
    val moeSpillBad = and {
    hasMoe,
    useQ4,
    (B >= 2),
    (B <= 4)
  }
    val narrowWriteS = (gdnRoMode == 0)
    val treeMutBad = ((gdnRoMode == 2) and narrowWriteS)
    all {
      lastChosenB' = B,
      ppSramBytes' = (if ((B <= 8)) 10304 else 11392),
      ppMoeDenseAdmitted' = (if ((hasMoe and useQ4)) true else ppMoeDenseAdmitted),
      dualK128PartitionViolations' = (if (kPartBad) (dualK128PartitionViolations + 1) else dualK128PartitionViolations),
      narrowGdnTreeWriteViolations' = (if (treeMutBad) (narrowGdnTreeWriteViolations + 1) else narrowGdnTreeWriteViolations),
      moeMidBatchRegSpillViolations' = (if (moeSpillBad) (moeMidBatchRegSpillViolations + 1) else moeMidBatchRegSpillViolations),
      q4GpuPacked' = q4GpuPacked, ppSlotRaceViolations' = ppSlotRaceViolations, ppBarrierPerIterMax' = ppBarrierPerIterMax, ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations, ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations, batchTile2dOobViolations' = batchTile2dOobViolations,
      moeSparseRoiDefectCount' = moeSparseRoiDefectCount, splitKViolations' = splitKViolations, dualKRegM1Violations' = dualKRegM1Violations, dualProjViolations' = dualProjViolations, spineConfineViolations' = spineConfineViolations, k1MconeViolations' = k1MconeViolations,
    },
  }

  action redMutantUnsafeK1Runway(dropOddTail: bool, treeWritesState: bool, moeForcesRegM4: bool): bool = all {
    dualK128PartitionViolations' = (if (dropOddTail) (dualK128PartitionViolations + 1) else dualK128PartitionViolations),
    narrowGdnTreeWriteViolations' = (if (treeWritesState) (narrowGdnTreeWriteViolations + 1) else narrowGdnTreeWriteViolations),
    moeMidBatchRegSpillViolations' = (if (moeForcesRegM4) (moeMidBatchRegSpillViolations + 1) else moeMidBatchRegSpillViolations),
    lastChosenB' = lastChosenB, q4GpuPacked' = q4GpuPacked, ppSramBytes' = ppSramBytes, ppSlotRaceViolations' = ppSlotRaceViolations, ppBarrierPerIterMax' = ppBarrierPerIterMax, ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
    ppMoeDenseAdmitted' = ppMoeDenseAdmitted, ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations, batchTile2dOobViolations' = batchTile2dOobViolations, moeSparseRoiDefectCount' = moeSparseRoiDefectCount, splitKViolations' = splitKViolations, dualKRegM1Violations' = dualKRegM1Violations,
    dualProjViolations' = dualProjViolations, spineConfineViolations' = spineConfineViolations, k1MconeViolations' = k1MconeViolations,
  }

  action stepDeterministicSplitKDispatch(B: int, N: int, nk64: int, S: int, scratchBytes: int): bool = all {
    (B >= 5),
    (B <= 16),
    (N >= 64),
    (N <= 4096),
    (nk64 >= 1),
    val validS = ((S == 2) or (S == 4))
    val zeroSlice = (not(validS) or (nk64 < S))
    val needBytes = (((S * B) * N) * 4)
    val scrBad = ((needBytes > scratchBytes) or (needBytes > 1048576))
    val bad = (zeroSlice or scrBad)
    all {
      lastChosenB' = B,
      ppSramBytes' = (if ((B <= 8)) 10304 else 11392),
      splitKViolations' = (if (bad) (splitKViolations + 1) else splitKViolations),
      q4GpuPacked' = q4GpuPacked, ppSlotRaceViolations' = ppSlotRaceViolations, ppBarrierPerIterMax' = ppBarrierPerIterMax, ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations, ppMoeDenseAdmitted' = ppMoeDenseAdmitted, ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations,
      batchTile2dOobViolations' = batchTile2dOobViolations, moeSparseRoiDefectCount' = moeSparseRoiDefectCount, dualK128PartitionViolations' = dualK128PartitionViolations, narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations, moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations, dualKRegM1Violations' = dualKRegM1Violations,
      dualProjViolations' = dualProjViolations, spineConfineViolations' = spineConfineViolations, k1MconeViolations' = k1MconeViolations,
    },
  }

  action stepDualKRegM1AndB34SplitK(nk64: int, dropOddTile: bool, B: int, S: int, N: int, scratchBytes: int): bool = all {
    (nk64 >= 1),
    (B >= 1),
    (B <= 8),
    ((S == 2) or (S == 4)),
    (N >= 64),
    (N <= 4096),
    val covered = (if ((dropOddTile and ((nk64 % 2) == 1))) (nk64 - 1) else nk64)
    val kMiss = (covered != nk64)
    val needScr = (if (((B >= 3) and (B <= 4))) (((S * B) * N) * 4) else 0)
    val scrOob = ((needScr > scratchBytes) or (needScr > 1048576))
    val bad = (kMiss or scrOob)
    all {
      lastChosenB' = B,
      dualKRegM1Violations' = (if (bad) (dualKRegM1Violations + 1) else dualKRegM1Violations),
      q4GpuPacked' = q4GpuPacked, ppSramBytes' = ppSramBytes, ppSlotRaceViolations' = ppSlotRaceViolations, ppBarrierPerIterMax' = ppBarrierPerIterMax, ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations, ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations, batchTile2dOobViolations' = batchTile2dOobViolations, moeSparseRoiDefectCount' = moeSparseRoiDefectCount, dualK128PartitionViolations' = dualK128PartitionViolations, narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations, moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
      splitKViolations' = splitKViolations, dualProjViolations' = dualProjViolations, spineConfineViolations' = spineConfineViolations, k1MconeViolations' = k1MconeViolations,
    },
  }

  action stepK1DualQ4GpuSingleDispatch(N0: int, N1: int, gx: int, useDisjointOffset: bool): bool = all {
    (N0 >= 64),
    (N1 >= 64),
    (gx >= 0),
    val gx0 = ((N0 + 63) / 64)
    val gx1 = ((N1 + 63) / 64)
    val bad = ((gx >= (gx0 + gx1)) or not(useDisjointOffset))
    all {
      dualProjViolations' = (if (bad) (dualProjViolations + 1) else dualProjViolations),
      lastChosenB' = lastChosenB, q4GpuPacked' = q4GpuPacked, ppSramBytes' = ppSramBytes, ppSlotRaceViolations' = ppSlotRaceViolations, ppBarrierPerIterMax' = ppBarrierPerIterMax, ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations,
      ppMoeDenseAdmitted' = ppMoeDenseAdmitted, ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations, batchTile2dOobViolations' = batchTile2dOobViolations, moeSparseRoiDefectCount' = moeSparseRoiDefectCount, dualK128PartitionViolations' = dualK128PartitionViolations, narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations,
      moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations, splitKViolations' = splitKViolations, dualKRegM1Violations' = dualKRegM1Violations, spineConfineViolations' = spineConfineViolations, k1MconeViolations' = k1MconeViolations,
    },
  }

  action stepMoePerRowConfinement(B: int, vc: int, rowB: int, bufU32Len: int, rootDrop: bool, extraMoeBytes: int): bool = all {
    (B >= 1),
    (B <= 64),
    (vc >= 1),
    (vc <= B),
    (rowB >= 0),
    (rowB < B),
    val idxDrop = (1 + rowB)
    val idxMass = (65 + rowB)
    val bufOob = or {
    (idxDrop >= bufU32Len),
    (idxMass >= bufU32Len),
    (idxDrop == idxMass)
  }
    val rootViol = ((rowB < vc) and rootDrop)
    val bad = or {
    bufOob,
    rootViol,
    (extraMoeBytes > 0)
  }
    all {
      lastChosenB' = B,
      spineConfineViolations' = (if (bad) (spineConfineViolations + 1) else spineConfineViolations),
      q4GpuPacked' = q4GpuPacked, ppSramBytes' = ppSramBytes, ppSlotRaceViolations' = ppSlotRaceViolations, ppBarrierPerIterMax' = ppBarrierPerIterMax, ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations, ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations, batchTile2dOobViolations' = batchTile2dOobViolations, moeSparseRoiDefectCount' = moeSparseRoiDefectCount, dualK128PartitionViolations' = dualK128PartitionViolations, narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations, moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
      splitKViolations' = splitKViolations, dualKRegM1Violations' = dualKRegM1Violations, dualProjViolations' = dualProjViolations, k1MconeViolations' = k1MconeViolations,
    },
  }

  action stepK1IntraRequestMconeWave(W: int, hasRecurrent: bool, coneOverlap: bool, extraWeightBytes: int, soloParityOk: bool): bool = all {
    (W >= 1),
    (W <= 16),
    val laneCap = (if (hasRecurrent) 8 else 16)
    val bad = or {
    coneOverlap,
    (W > laneCap),
    (extraWeightBytes > 0),
    not(soloParityOk)
  }
    all {
      lastChosenB' = W,
      k1MconeViolations' = (if (bad) (k1MconeViolations + 1) else k1MconeViolations),
      q4GpuPacked' = q4GpuPacked, ppSramBytes' = ppSramBytes, ppSlotRaceViolations' = ppSlotRaceViolations, ppBarrierPerIterMax' = ppBarrierPerIterMax, ppLmScratchOverflowViolations' = ppLmScratchOverflowViolations, ppMoeDenseAdmitted' = ppMoeDenseAdmitted,
      ppCrossoverRegSpillViolations' = ppCrossoverRegSpillViolations, batchTile2dOobViolations' = batchTile2dOobViolations, moeSparseRoiDefectCount' = moeSparseRoiDefectCount, dualK128PartitionViolations' = dualK128PartitionViolations, narrowGdnTreeWriteViolations' = narrowGdnTreeWriteViolations, moeMidBatchRegSpillViolations' = moeMidBatchRegSpillViolations,
      splitKViolations' = splitKViolations, dualKRegM1Violations' = dualKRegM1Violations, dualProjViolations' = dualProjViolations, spineConfineViolations' = spineConfineViolations,
    },
  }

  action baseStep = any {
    {
      nondet B = oneOf(Set(1, 2, 4, 8, 16, 32, 64))
      nondet hasMoe = oneOf(Set(false, true))
      nondet denseBytesMb = oneOf(Set(1100, 2254, 5200))
      nondet kp = oneOf(Set(0, 1, 39, 143))
      stepQ4PingPongParetoDispatch(B, hasMoe, denseBytesMb, kp, 248320)
    },
    {
      nondet B = oneOf(Set(1, 2, 4, 8, 16))
      nondet nt32 = oneOf(Set(3, 40, 44, 143, 144))
      nondet hasMoe = oneOf(Set(false, true))
      nondet gdnRoMode = oneOf(Set(0, 1, 2))
      stepK1DualK128AndNarrowGdnRunway(B, nt32, hasMoe, gdnRoMode)
    },
    {
      nondet B = oneOf(Set(5, 8, 16))
      nondet N = oneOf(Set(1024, 2560, 4096))
      nondet nk64 = oneOf(Set(40, 64, 144))
      nondet S = oneOf(Set(2, 4))
      stepDeterministicSplitKDispatch(B, N, nk64, S, 1048576)
    },
    {
      nondet nk64 = oneOf(Set(1, 40, 44, 64, 143, 144))
      nondet B = oneOf(Set(1, 3, 4))
      nondet S = oneOf(Set(2, 4))
      stepDualKRegM1AndB34SplitK(nk64, false, B, S, 2560, 1048576)
    },
    {
      nondet gx = oneOf(Set(0, 15, 16, 31))
      stepK1DualQ4GpuSingleDispatch(1024, 1024, gx, true)
    },
    {
      nondet B = oneOf(Set(4, 8, 16))
      nondet rowB = oneOf(Set(0, 1, 3))
      stepMoePerRowConfinement(B, 1, rowB, 129, false, 0)
    },
    {
      nondet W = oneOf(Set(2, 4, 8))
      nondet hasRecurrent = oneOf(Set(false, true))
      stepK1IntraRequestMconeWave(W, hasRecurrent, false, 0, true)
    },
  }

  val invQ4PingPongParetoSafe = and {
    (ppSramBytes <= 32768),
    (ppSlotRaceViolations == 0),
    (ppBarrierPerIterMax <= 1),
    (ppLmScratchOverflowViolations == 0),
    (ppCrossoverRegSpillViolations == 0)
  }
  val invQ4BatchTile2dAndMoeSparseRoiSafe = ((batchTile2dOobViolations == 0) and (moeSparseRoiDefectCount == 0))
  val invK1DualK128AndMoeParetoSafe = ((dualK128PartitionViolations == 0) and (moeMidBatchRegSpillViolations == 0))
  val invNarrowGdnRegisterSafety = (narrowGdnTreeWriteViolations == 0)
  val invDeterministicSplitKSafe = (splitKViolations == 0)
  val invDualKRegM1AndB34SplitKSafe = (dualKRegM1Violations == 0)
  val invK1DualQ4GpuSingleDispatchSafe = (dualProjViolations == 0)
  val invMoePerRowConfinementSafe = (spineConfineViolations == 0)
  val invK1IntraRequestMconeSafe = (k1MconeViolations == 0)

  val invAll = all {
    invQ4PingPongParetoSafe,
    invQ4BatchTile2dAndMoeSparseRoiSafe,
    invK1DualK128AndMoeParetoSafe,
    invNarrowGdnRegisterSafety,
    invDeterministicSplitKSafe,
    invDualKRegM1AndB34SplitKSafe,
    invK1DualQ4GpuSingleDispatchSafe,
    invMoePerRowConfinementSafe,
    invK1IntraRequestMconeSafe,
  }
}

module q4gpu_mma_splitk_and_dual_proj_spec {
  import q4gpu_mma_splitk_and_dual_proj_base.*
  export q4gpu_mma_splitk_and_dual_proj_base.*

  action step = baseStep

  run testQ4PingPongDenseAndMoeBackboneAdmitted =
    init
      .then(stepQ4PingPongParetoDispatch(8, false, 2254, 39, 248320))
      .then(stepQ4PingPongParetoDispatch(16, true, 1150, 143, 262144))
      .expect(and {
    invAll,
    (ppSramBytes == 11392),
    ppMoeDenseAdmitted
  })

  run testNegMutantQ4PingPongSlotRaceCaught =
    init
      .then(redMutantUnsafeQ4PingPong(11392, true, 1, false))
      .expect(and {
    not(invQ4PingPongParetoSafe),
    not(invAll)
  })

  run testNegMutantQ4PingPongSramOverflowCaught =
    init
      .then(redMutantUnsafeQ4PingPong(36864, false, 2, false))
      .expect(and {
    not(invQ4PingPongParetoSafe),
    not(invAll)
  })

  run testNegMutantQ4RegLmHeadM4SpillCaught =
    init
      .then(redMutantUnsafeQ4PingPong(2048, false, 1, true))
      .expect(and {
    not(invQ4PingPongParetoSafe),
    not(invAll)
  })

  run test2dQ4TileAtB32Admitted =
    init
      .then(stepQ4PingPongParetoDispatch(32, true, 883, 44, 262144))
      .expect(and {
    invAll,
    (lastChosenB == 32)
  })

  run testNegMutantQ4Tile1dOverflowAtB32Caught =
    init
      .then(redMutantUnsafe2dTilingOrMoeRoi(32, 1, false))
      .expect(and {
    not(invQ4BatchTile2dAndMoeSparseRoiSafe),
    not(invAll)
  })

  run testNegMutantMoeRoiMissingReverifyStepsCaught =
    init
      .then(redMutantUnsafe2dTilingOrMoeRoi(16, 1, true))
      .expect(and {
    not(invQ4BatchTile2dAndMoeSparseRoiSafe),
    not(invAll)
  })

  run testK1DualK128AndNarrowGdnRunwayAdmitted =
    init
      .then(stepK1DualK128AndNarrowGdnRunway(1, 44, true, 0))
      .then(stepK1DualK128AndNarrowGdnRunway(4, 44, true, 0))
      .then(stepK1DualK128AndNarrowGdnRunway(8, 143, false, 2))
      .then(stepK1DualK128AndNarrowGdnRunway(16, 144, false, 0))
      .expect(and {
    invAll,
    ppMoeDenseAdmitted,
    (ppSramBytes == 11392)
  })

  run testNegMutantDualK128OddTailDropCaught =
    init
      .then(redMutantUnsafeK1Runway(true, false, false))
      .expect(and {
    not(invK1DualK128AndMoeParetoSafe),
    not(invAll)
  })

  run testNegMutantNarrowGdnTreeMutatesStateCaught =
    init
      .then(redMutantUnsafeK1Runway(false, true, false))
      .expect(and {
    not(invNarrowGdnRegisterSafety),
    not(invAll)
  })

  run testNegMutantMoeMidBatchQ4RegSpillCaught =
    init
      .then(redMutantUnsafeK1Runway(false, false, true))
      .expect(and {
    not(invK1DualK128AndMoeParetoSafe),
    not(invAll)
  })

  run testDeterministicSplitKAdmitted =
    init
      .then(stepDeterministicSplitKDispatch(8, 2560, 144, 4, 1048576))
      .then(stepDeterministicSplitKDispatch(16, 2560, 64, 4, 1048576))
      .then(stepDeterministicSplitKDispatch(8, 1024, 40, 4, 1048576))
      .expect(and {
    invAll,
    invDeterministicSplitKSafe
  })

  run testNegMutantSplitKScratchOverflowCaught =
    init
      .then(stepDeterministicSplitKDispatch(16, 4096, 144, 4, 524288))
      .expect(and {
    not(invDeterministicSplitKSafe),
    not(invAll)
  })

  run testNegMutantSplitKZeroSliceCaught =
    init
      .then(stepDeterministicSplitKDispatch(8, 2560, 2, 4, 1048576))
      .expect(and {
    not(invDeterministicSplitKSafe),
    not(invAll)
  })

  run testDualKRegM1AndB34SplitKAdmitted =
    init
      .then(stepDualKRegM1AndB34SplitK(143, false, 1, 4, 2560, 1048576))
      .then(stepDualKRegM1AndB34SplitK(144, false, 4, 4, 2560, 1048576))
      .then(stepDualKRegM1AndB34SplitK(64, false, 3, 4, 2560, 1048576))
      .expect(and {
    invAll,
    invDualKRegM1AndB34SplitKSafe
  })

  run testNegMutantDualKRegM1DropsOddKTileCaught =
    init
      .then(stepDualKRegM1AndB34SplitK(143, true, 1, 4, 2560, 1048576))
      .expect(and {
    not(invDualKRegM1AndB34SplitKSafe),
    not(invAll)
  })

  run testNegMutantB4SplitKScratchOverflowCaught =
    init
      .then(stepDualKRegM1AndB34SplitK(144, false, 4, 4, 4096, 131072))
      .expect(and {
    not(invDualKRegM1AndB34SplitKSafe),
    not(invAll)
  })

  run testK1DualQ4GpuSingleDispatchAdmitted =
    init
      .then(stepK1DualQ4GpuSingleDispatch(8192, 4096, 191, true))
      .then(stepK1DualQ4GpuSingleDispatch(1024, 1024, 31, true))
      .expect(and {
    invAll,
    invK1DualQ4GpuSingleDispatchSafe
  })

  run testNegMutantDualQ4GpuOutputAliasCaught =
    init
      .then(stepK1DualQ4GpuSingleDispatch(8192, 4096, 128, false))
      .expect(and {
    not(invK1DualQ4GpuSingleDispatchSafe),
    not(invAll)
  })

  run testMoePerRowConfinementAdmitted =
    init
      .then(stepMoePerRowConfinement(8, 1, 0, 129, false, 0))
      .then(stepMoePerRowConfinement(16, 1, 15, 129, false, 0))
      .expect(and {
    invAll,
    invMoePerRowConfinementSafe
  })

  run testNegMutantMoeDropsRootSpineCaught =
    init
      .then(stepMoePerRowConfinement(8, 1, 0, 129, true, 0))
      .expect(and {
    not(invMoePerRowConfinementSafe),
    not(invAll)
  })

  run testNegMutantMoeLegacy16BBufferOobCaught =
    init
      .then(stepMoePerRowConfinement(8, 1, 7, 4, false, 0))
      .expect(and {
    not(invMoePerRowConfinementSafe),
    not(invAll)
  })

  run testK1IntraRequestMconeWaveAdmitted =
    init
      .then(stepK1IntraRequestMconeWave(8, true, false, 0, true))
      .then(stepK1IntraRequestMconeWave(16, false, false, 0, true))
      .expect(and {
    invAll,
    invK1IntraRequestMconeSafe
  })

  run testNegMutantK1MconeConeOverlapCaught =
    init
      .then(stepK1IntraRequestMconeWave(4, true, true, 0, true))
      .expect(and {
    not(invK1IntraRequestMconeSafe),
    not(invAll)
  })

  run testNegMutantK1MconeBankedGdnCapOverflowCaught =
    init
      .then(stepK1IntraRequestMconeWave(16, true, false, 0, true))
      .expect(and {
    not(invK1IntraRequestMconeSafe),
    not(invAll)
  })
}

module neg1_pingpong_sram_overflow {
  import q4gpu_mma_splitk_and_dual_proj_base.*

  action step = any {
    baseStep,
    redMutantUnsafeQ4PingPong(36864, true, 2, false),
  }
}

module neg2_k1_odd_tail_drop {
  import q4gpu_mma_splitk_and_dual_proj_base.*

  action step = any {
    baseStep,
    redMutantUnsafeK1Runway(true, false, false),
  }
}

module neg3_moe_drops_root_spine {
  import q4gpu_mma_splitk_and_dual_proj_base.*

  action step = any {
    {
      nondet B = oneOf(Set(1, 2, 4, 8, 16, 32, 64))
      nondet hasMoe = oneOf(Set(false, true))
      nondet denseBytesMb = oneOf(Set(1100, 2254, 5200))
      nondet kp = oneOf(Set(0, 1, 39, 143))
      stepQ4PingPongParetoDispatch(B, hasMoe, denseBytesMb, kp, 248320)
    },
    {
      nondet B = oneOf(Set(1, 2, 4, 8, 16))
      nondet nt32 = oneOf(Set(3, 40, 44, 143, 144))
      nondet hasMoe = oneOf(Set(false, true))
      nondet gdnRoMode = oneOf(Set(0, 1, 2))
      stepK1DualK128AndNarrowGdnRunway(B, nt32, hasMoe, gdnRoMode)
    },
    {
      nondet B = oneOf(Set(5, 8, 16))
      nondet N = oneOf(Set(1024, 2560, 4096))
      nondet nk64 = oneOf(Set(40, 64, 144))
      nondet S = oneOf(Set(2, 4))
      stepDeterministicSplitKDispatch(B, N, nk64, S, 1048576)
    },
    {
      nondet nk64 = oneOf(Set(1, 40, 44, 64, 143, 144))
      nondet B = oneOf(Set(1, 3, 4))
      nondet S = oneOf(Set(2, 4))
      stepDualKRegM1AndB34SplitK(nk64, false, B, S, 2560, 1048576)
    },
    {
      nondet gx = oneOf(Set(0, 15, 16, 31))
      stepK1DualQ4GpuSingleDispatch(1024, 1024, gx, true)
    },
    {
      nondet B = oneOf(Set(4, 8, 16))
      nondet rowB = oneOf(Set(0, 1, 3))
      stepMoePerRowConfinement(B, 1, rowB, 129, true, 0)
    },
    {
      nondet W = oneOf(Set(2, 4, 8))
      nondet hasRecurrent = oneOf(Set(false, true))
      stepK1IntraRequestMconeWave(W, hasRecurrent, false, 0, true)
    },
  }
}

module neg4_k1_mcone_cone_overlap {
  import q4gpu_mma_splitk_and_dual_proj_base.*

  action step = any {
    {
      nondet B = oneOf(Set(1, 2, 4, 8, 16, 32, 64))
      nondet hasMoe = oneOf(Set(false, true))
      nondet denseBytesMb = oneOf(Set(1100, 2254, 5200))
      nondet kp = oneOf(Set(0, 1, 39, 143))
      stepQ4PingPongParetoDispatch(B, hasMoe, denseBytesMb, kp, 248320)
    },
    {
      nondet B = oneOf(Set(1, 2, 4, 8, 16))
      nondet nt32 = oneOf(Set(3, 40, 44, 143, 144))
      nondet hasMoe = oneOf(Set(false, true))
      nondet gdnRoMode = oneOf(Set(0, 1, 2))
      stepK1DualK128AndNarrowGdnRunway(B, nt32, hasMoe, gdnRoMode)
    },
    {
      nondet B = oneOf(Set(5, 8, 16))
      nondet N = oneOf(Set(1024, 2560, 4096))
      nondet nk64 = oneOf(Set(40, 64, 144))
      nondet S = oneOf(Set(2, 4))
      stepDeterministicSplitKDispatch(B, N, nk64, S, 1048576)
    },
    {
      nondet nk64 = oneOf(Set(1, 40, 44, 64, 143, 144))
      nondet B = oneOf(Set(1, 3, 4))
      nondet S = oneOf(Set(2, 4))
      stepDualKRegM1AndB34SplitK(nk64, false, B, S, 2560, 1048576)
    },
    {
      nondet gx = oneOf(Set(0, 15, 16, 31))
      stepK1DualQ4GpuSingleDispatch(1024, 1024, gx, true)
    },
    {
      nondet B = oneOf(Set(4, 8, 16))
      nondet rowB = oneOf(Set(0, 1, 3))
      stepMoePerRowConfinement(B, 1, rowB, 129, false, 0)
    },
    {
      nondet W = oneOf(Set(2, 4, 8))
      nondet hasRecurrent = oneOf(Set(false, true))
      stepK1IntraRequestMconeWave(W, hasRecurrent, true, 0, true)
    },
  }
}
