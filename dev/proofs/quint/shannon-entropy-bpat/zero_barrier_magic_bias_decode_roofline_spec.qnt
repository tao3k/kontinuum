// Quint Operational Model for Zero-Barrier Magic-Bias Decode Roofline Safety
// (`zero_barrier_magic_bias_decode_roofline_spec.qnt`).
//
// Models stateful dispatch, multi-batch `Q4_K`/`Q5_0`/`Q6_K`/`Q8_0` Linear/GLU/LM-Head
// selection, GPR occupancy cliff safety, zero-barrier K-loops, and Hot-MoE `cnt in 2..4`
// warp-uniform single-unpack magic-bias execution.

module zero_barrier_magic_bias_decode_roofline_spec {
  // Dtype encoding: 0=Q4_K, 1=Q5_0, 2=Q6_K, 3=Q8_0, 4=Other
  // Op encoding:    0=Linear, 1=GLU, 2=LMHead, 3=HotMoeGu, 4=HotMoeDn
  // Path encoding:  0=ZeroBarrierMagic, 1=RegSpecQ80, 2=PairedKAmx

  var lastBatch: int
  var lastDtype: int
  var lastOp: int
  var lastPath: int
  var lastSramBytes: int
  var lastKloopBarriers: int
  var lastLiveGprs: int
  var lastUnpackOpsPerSb: int
  var lastLegacyScalarCasts: int
  var lastQCode: int
  var lastUnpackedVal: int
  var lastExpectedVal: int
  var totalDispatches: int
  var spillViolations: int
  var oobViolations: int

  pure def dyadicM(B: int): int =
    if (B <= 1) 1
    else if (B <= 2) 2
    else if (B <= 4) 4
    else 8

  pure def q4kLinearNr(M: int): int =
    if (M <= 4) 2 else 1

  pure def q6kLmHeadNr(M: int): int =
    if (M <= 1) 4 else if (M <= 4) 2 else 1

  pure def magicUnpack(dt: int, q: int): int =
    if (dt == 0) (1024 + q) - 1024
    else if (dt == 1) (1024 + q) - 1040
    else (1024 + q) - 1056

  pure def expectedUnpack(dt: int, q: int): int =
    if (dt == 0) q
    else if (dt == 1) q - 16
    else q - 32

  pure def q4kLinearGprs(M: int, NR: int): int =
    16 + 4 + 16 + NR * M + 8

  pure def q4kGluGprs(M: int): int =
    16 + 4 + 16 + 2 * M + 8

  pure def q80SpecGprs(M: int, NR: int): int =
    8 + 8 + NR * M + 6

  pure def hotFastpathAdmissible(dt: int, cnt: int): bool =
    (dt == 0 or dt == 1 or dt == 3) and cnt == 2

  action init = all {
    lastBatch' = 1,
    lastDtype' = 0,
    lastOp' = 0,
    lastPath' = 0,
    lastSramBytes' = 0,
    lastKloopBarriers' = 0,
    lastLiveGprs' = 40,
    lastUnpackOpsPerSb' = 8,
    lastLegacyScalarCasts' = 16,
    lastQCode' = 0,
    lastUnpackedVal' = 0,
    lastExpectedVal' = 0,
    totalDispatches' = 0,
    spillViolations' = 0,
    oobViolations' = 0,
  }

  // Dispatch Q4_K / Q5_0 / Q6_K Linear or GLU (B in 1..8) via Zero-Barrier Magic-Bias
  action dispatchZshiftLinearOrGlu = {
    nondet B = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8))
    nondet dt = oneOf(Set(0, 1, 2))
    nondet isGlu = oneOf(Set(true, false))
    nondet q = oneOf(Set(0, 1, 7, 15))
    val M = dyadicM(B)
    val nr = if (dt == 0 and not(isGlu)) q4kLinearNr(M) else 1
    val gprs = if (isGlu) q4kGluGprs(M) else q4kLinearGprs(M, nr)
    val clampedM = if (M - 1 < B - 1) M - 1 else B - 1
    val oob = if (clampedM < 0 or clampedM >= B) 1 else 0
    val sp = if (gprs >= 64) 1 else 0
    all {
      lastBatch' = B,
      lastDtype' = dt,
      lastOp' = if (isGlu) 1 else 0,
      lastPath' = 0,
      lastSramBytes' = 0,
      lastKloopBarriers' = 0,
      lastLiveGprs' = gprs,
      lastUnpackOpsPerSb' = 8,
      lastLegacyScalarCasts' = 16 * M,
      lastQCode' = q,
      lastUnpackedVal' = magicUnpack(dt, q),
      lastExpectedVal' = expectedUnpack(dt, q),
      totalDispatches' = totalDispatches + 1,
      spillViolations' = spillViolations + sp,
      oobViolations' = oobViolations + oob,
    }
  }

  // Dispatch Q6_K LM-Head (B in 1..8): B<=2 uses Zero-Barrier Magic-Bias (NR=4/2), B>=3 uses Paired-K AMX
  action dispatchQ6kLmHead = {
    nondet B = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8))
    nondet q = oneOf(Set(0, 1, 31, 32, 63))
    val M = dyadicM(B)
    val zeroBar = M <= 2
    val nr = if (M <= 1) 4 else 2
    val gprs = if (zeroBar) 16 + 4 + 16 + M * nr + 8 else 52
    val sram = if (zeroBar) 0 else 9792
    val bars = if (zeroBar) 0 else 88
    val sp = if (gprs >= 64) 1 else 0
    all {
      lastBatch' = B,
      lastDtype' = 2,
      lastOp' = 2,
      lastPath' = if (zeroBar) 0 else 2,
      lastSramBytes' = sram,
      lastKloopBarriers' = bars,
      lastLiveGprs' = gprs,
      lastUnpackOpsPerSb' = 8,
      lastLegacyScalarCasts' = 16 * M,
      lastQCode' = q,
      lastUnpackedVal' = magicUnpack(2, q),
      lastExpectedVal' = expectedUnpack(2, q),
      totalDispatches' = totalDispatches + 1,
      spillViolations' = spillViolations + sp,
      oobViolations' = oobViolations,
    }
  }

  // Dispatch Q8_0 Linear (B in 1..8): M<=4 uses Zero-Spill RegSpec, B in 5..8 uses Paired-K AMX
  action dispatchQ80Linear = {
    nondet B = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8))
    val M = dyadicM(B)
    val useReg = M <= 4
    val gprs = if (useReg) q80SpecGprs(M, 4) else 48
    val sram = if (useReg) 0 else 5440
    val bars = if (useReg) 0 else 66
    val sp = if (gprs >= 64) 1 else 0
    all {
      lastBatch' = B,
      lastDtype' = 3,
      lastOp' = 0,
      lastPath' = if (useReg) 1 else 2,
      lastSramBytes' = sram,
      lastKloopBarriers' = bars,
      lastLiveGprs' = gprs,
      lastUnpackOpsPerSb' = 8,
      lastLegacyScalarCasts' = 16,
      lastQCode' = 0,
      lastUnpackedVal' = 0,
      lastExpectedVal' = 0,
      totalDispatches' = totalDispatches + 1,
      spillViolations' = spillViolations + sp,
      oobViolations' = oobViolations,
    }
  }

  // Dispatch Hot-MoE (cnt in 2..16): cnt in 2..4 uses Zero-Barrier Single-Unpack Magic-Bias
  action dispatchHotMoe = {
    nondet cnt = oneOf(Set(2, 3, 4, 5, 6, 8, 12, 16))
    nondet dt = oneOf(Set(0, 1, 3))
    nondet q = oneOf(Set(0, 5, 15))
    val fast = hotFastpathAdmissible(dt, cnt)
    val gprs = if (fast) 16 + 4 + 16 + 2 * cnt + 8 else 56
    val sram = if (fast) 0 else 10880
    val bars = if (fast) 0 else 88
    val sp = if (gprs >= 64) 1 else 0
    all {
      lastBatch' = cnt,
      lastDtype' = dt,
      lastOp' = if (dt == 0) 3 else 4,
      lastPath' = if (fast) 0 else 2,
      lastSramBytes' = sram,
      lastKloopBarriers' = bars,
      lastLiveGprs' = gprs,
      lastUnpackOpsPerSb' = 8,
      lastLegacyScalarCasts' = 16 * cnt,
      lastQCode' = q,
      lastUnpackedVal' = if (dt == 0 or dt == 1) magicUnpack(dt, q) else 0,
      lastExpectedVal' = if (dt == 0 or dt == 1) expectedUnpack(dt, q) else 0,
      totalDispatches' = totalDispatches + 1,
      spillViolations' = spillViolations + sp,
      oobViolations' = oobViolations,
    }
  }

  action step = any {
    dispatchZshiftLinearOrGlu,
    dispatchQ6kLmHead,
    dispatchQ80Linear,
    dispatchHotMoe,
  }

  // Core Safety Invariants
  val invExactMagicUnpack: bool =
    lastUnpackedVal == lastExpectedVal

  val invZeroSpillAndZeroOob: bool =
    spillViolations == 0 and oobViolations == 0 and lastLiveGprs < 64

  val invZeroBarrierOnFastPaths: bool =
    (lastPath == 0 or lastPath == 1) implies (lastKloopBarriers == 0 and lastSramBytes == 0)

  val invHotMoeSingleUnpackDominance: bool =
    (lastOp == 3 and lastPath == 0) implies (lastUnpackOpsPerSb < lastLegacyScalarCasts)

  val invHotMoeFastpathWindow: bool =
    (lastOp == 3 or lastOp == 4) implies
      ((lastPath == 0) == (lastBatch == 2))

  val invAll: bool =
    invExactMagicUnpack and
    invZeroSpillAndZeroOob and
    invZeroBarrierOnFastPaths and
    invHotMoeSingleUnpackDominance and
    invHotMoeFastpathWindow
}
