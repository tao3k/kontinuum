// Quint model for Dyadic Split-K Partition Lattice, Pre-Execution Causal
// Certificate Tau Attribution, and Zero-Drift FP32 Dual-Weight GLU Dominance.
module dyadic_splitk_causal_tau_and_fp32_glu_spec {

  pure def isDyadicSplitK(p: int): bool =
    p == 1 or p == 2 or p == 4 or p == 8 or p == 16

  pure def dyadicSplitKFloor(p: int): int =
    if (p >= 16) 16
    else if (p >= 8) 8
    else if (p >= 4) 4
    else if (p >= 2) 2
    else 1

  pure def ceilDiv(a: int, b: int): int =
    if (b <= 0) 0 else (a + b - 1) / b

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def selectSplitsDyadic(
    seqLen: int, nKv: int, gsize: int, B: int, qPerTg: int, maxSplits: int
  ): int = {
    val capP = maxInt(1, minInt(16, maxSplits))
    val nQgrp = ceilDiv(gsize * maxInt(1, B), maxInt(1, qPerTg))
    val baseTgs = maxInt(1, nKv * nQgrp)
    if (seqLen <= 512) 1
    else if (seqLen <= 1024) {
      val want = if (baseTgs * 2 >= 32) 2 else if (baseTgs * 4 >= 32) 4 else 8
      dyadicSplitKFloor(minInt(capP, maxInt(1, minInt(want, seqLen / 128))))
    } else {
      val targetTgs = if (seqLen >= 8192 or (qPerTg <= 8 and seqLen >= 2048)) 128 else 64
      val want =
        if (baseTgs >= targetTgs) 2
        else if (baseTgs * 4 >= targetTgs) 4
        else if (baseTgs * 8 >= targetTgs) 8
        else 16
      dyadicSplitKFloor(minInt(capP, maxInt(1, minInt(want, seqLen / 128))))
    }
  }

  pure def resolveTauCertRank(execRankOpt: int, liveRank: int): int =
    if (execRankOpt >= 0) execRankOpt else liveRank

  pure def unifiedLane(rank: int): int =
    if (rank >= 2) 2 else 0

  pure def gluEpilogueFactorMilli(isGlu: bool, stagedW: int, isFp16: bool): int =
    if (isGlu and stagedW >= 2) {
      if (isFp16) 1050 else 940
    } else {
      if (isFp16) 1000 else 1030
    }

  // State variables
  var prewarmSynced: bool
  var prewarmedSplits: Set[int]
  var liveSeqLen: int
  var liveSplits: int
  var splitKMisses: int
  var liveCertRank: int
  var lane0MaxObsMs: int
  var lane2MinObsMs: int
  var gluSelectedFp32: bool
  var gluFp32Cost: int
  var gluFp16Cost: int

  action init = all {
    prewarmSynced' = false,
    prewarmedSplits' = Set(),
    liveSeqLen' = 32,
    liveSplits' = 1,
    splitKMisses' = 0,
    liveCertRank' = 1,
    lane0MaxObsMs' = 45,
    lane2MinObsMs' = 66,
    gluSelectedFp32' = true,
    gluFp32Cost' = 0,
    gluFp16Cost' = 1,
  }

  // Prewarm with composable pre-submit sync across {0, 256, 520, 1088, 2048}.
  action runPrewarm = all {
    not(prewarmSynced),
    prewarmSynced' = true,
    prewarmedSplits' = Set(1, 2, 4, 8, 16),
    liveSeqLen' = liveSeqLen,
    liveSplits' = 1,
    splitKMisses' = 0,
    liveCertRank' = liveCertRank,
    lane0MaxObsMs' = lane0MaxObsMs,
    lane2MinObsMs' = lane2MinObsMs,
    gluSelectedFp32' = gluSelectedFp32,
    gluFp32Cost' = gluFp32Cost,
    gluFp16Cost' = gluFp16Cost,
  }

  // Live multi-turn decode wave across arbitrary seqLen & batch B,
  // with pre-commit entropy sync morphing certRank AFTER GPU verify wait and
  // BEFORE causal tau observation.
  action runLiveDecodeWave = {
    nondet deltaSeq = oneOf(Set(1, 4, 8, 64, 128, 300, 512, 1024))
    nondet B = oneOf(Set(1, 2, 4, 8, 16))
    nondet nextRank = oneOf(Set(0, 1, 2))
    val nextSeq = minInt(16384, liveSeqLen + deltaSeq)
    val p = selectSplitsDyadic(nextSeq, 2, 8, B, 8, 16)
    val missInc = if (p.in(prewarmedSplits)) 0 else 1
    val execRank = liveCertRank
    val waveMs = if (execRank >= 2) 66 else 45
    // Post-wave entropy sync mutates liveCertRank BEFORE tau observation;
    // causal attribution uses pre-execution execRank!
    val obsRank = resolveTauCertRank(execRank, nextRank)
    val obsLane = unifiedLane(obsRank)
    val nxtL0 = if (obsLane == 0) maxInt(lane0MaxObsMs, waveMs) else lane0MaxObsMs
    val nxtL2 = if (obsLane == 2) minInt(lane2MinObsMs, waveMs) else lane2MinObsMs
    all {
      prewarmSynced,
      prewarmSynced' = prewarmSynced,
      prewarmedSplits' = prewarmedSplits,
      liveSeqLen' = nextSeq,
      liveSplits' = p,
      splitKMisses' = splitKMisses + missInc,
      liveCertRank' = nextRank,
      lane0MaxObsMs' = nxtL0,
      lane2MinObsMs' = nxtL2,
      gluSelectedFp32' = gluSelectedFp32,
      gluFp32Cost' = gluFp32Cost,
      gluFp16Cost' = gluFp16Cost,
    }
  }

  // Evaluate Q4_K dual-weight GLU tile selection on memory-bound decode B <= 8.
  action evalGluTileChoice = {
    nondet tMem = oneOf(Set(100, 150, 200, 300))
    nondet tComp32 = oneOf(Set(10, 15, 20, 25))
    val smooth32 = tMem + (tComp32 * 2) / 10
    val smooth16 = tMem + ((tComp32 / 2) * 2) / 10
    val c32 = smooth32 * gluEpilogueFactorMilli(true, 2, false)
    val c16 = smooth16 * gluEpilogueFactorMilli(true, 2, true)
    all {
      prewarmSynced' = prewarmSynced,
      prewarmedSplits' = prewarmedSplits,
      liveSeqLen' = liveSeqLen,
      liveSplits' = liveSplits,
      splitKMisses' = splitKMisses,
      liveCertRank' = liveCertRank,
      lane0MaxObsMs' = lane0MaxObsMs,
      lane2MinObsMs' = lane2MinObsMs,
      gluSelectedFp32' = c32 < c16,
      gluFp32Cost' = c32,
      gluFp16Cost' = c16,
    }
  }

  action step = any {
    runPrewarm,
    runLiveDecodeWave,
    evalGluTileChoice,
  }

  val invDyadicSplitK = isDyadicSplitK(liveSplits)
  val invZeroSplitKMisses = splitKMisses == 0
  val invNoFastLaneContamination = lane0MaxObsMs <= 45
  val invNoExactLaneContamination = lane2MinObsMs >= 66
  val invLaneOrderingPreserved = lane0MaxObsMs < lane2MinObsMs
  val invGluZeroDriftFp32Dominant = gluSelectedFp32 and (gluFp32Cost < gluFp16Cost)

  val invAll = all {
    invDyadicSplitK,
    invZeroSplitKMisses,
    invNoFastLaneContamination,
    invNoExactLaneContamination,
    invLaneOrderingPreserved,
    invGluZeroDriftFp32Dominant,
  }
}
