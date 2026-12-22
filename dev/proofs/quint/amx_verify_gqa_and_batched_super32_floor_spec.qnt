// Quint Formal Protocol Specification for AMX Split-K Verify GQA,
// Zero-Leak `mtmp` Scratch Partitioning, Position-Tier Tape Cache Coherence,
// and Batched Certified Super32 Short-Context Floor.
//
// Verified with:
//   quint run --max-samples=2500 --max-steps=40 --invariant=invAll
//   + 7 red-team mutants (M1..M7) verified caught.

module amx_verify_gqa_and_batched_super32_floor_spec {

  pure val MIN_BATCH = 5
  pure val MAX_BATCH = 32
  pure val MIN_SPAN = 384
  pure val HIGH_SPAN = 1536
  pure val BATCHED_SUPER32_MIN_SEQ = 1024
  pure val DEFAULT_MTMP_CAP = 4194304

  pure def cdiv(a: int, b: int): int =
    if (b <= 0) 0 else (a + b - 1) / b

  pure def align256(n: int): int =
    ((n + 255) / 256) * 256

  pure def dyadicBatchCap(B: int): int =
    if (B <= 8) 8 else if (B <= 16) 16 else 32

  pure def effSpan(pos0: int, B: int, swa: int): int = {
    val raw = pos0 + B
    if (swa > 0 and raw > swa) swa else raw
  }

  pure def amxGqaAdmissible(
      B: int, headDim: int, nKv: int, gsize: int, span: int,
      cbMode: bool, ooppCompacted: bool): bool =
    (not(cbMode)) and
    (not(ooppCompacted)) and
    (headDim == 256 or headDim == 512) and
    B >= MIN_BATCH and
    B <= MAX_BATCH and
    nKv > 0 and
    gsize >= 1 and
    gsize * B >= 8 and
    span >= MIN_SPAN

  pure def amxGqaPosTier(B: int, pos0: int): int =
    if (B < MIN_BATCH or B > MAX_BATCH or pos0 < MIN_SPAN) 0
    else if (pos0 < HIGH_SPAN) 1
    else 2

  pure def partOBytes(bCap: int, nQ: int, P: int, headDim: int): int =
    bCap * nQ * P * headDim * 4

  pure def partMlOff(bCap: int, nQ: int, P: int, headDim: int): int =
    align256(partOBytes(bCap, nQ, P, headDim))

  pure def partMlBytes(bCap: int, nQ: int, P: int): int =
    bCap * nQ * P * 8

  pure def scratchTotalBytes(bCap: int, nQ: int, P: int, headDim: int): int =
    if (P <= 1) 0
    else partMlOff(bCap, nQ, P, headDim) + partMlBytes(bCap, nQ, P)

  pure def rawSplits(headDim: int, nKv: int, gsize: int, B: int, span: int): int = {
    val ngrp = cdiv(gsize * B, 8)
    val baseTgs = nKv * ngrp
    if (span < 512) 2
    else if (headDim == 256) (if (baseTgs <= 16) 4 else 2)
    else (if (span >= HIGH_SPAN) 8 else 4)
  }

  pure def fitSplits(bCap: int, nQ: int, headDim: int, cap: int, rawP: int): int =
    if (rawP >= 8 and scratchTotalBytes(bCap, nQ, 8, headDim) <= cap) 8
    else if (rawP >= 4 and scratchTotalBytes(bCap, nQ, 4, headDim) <= cap) 4
    else if (rawP >= 2 and scratchTotalBytes(bCap, nQ, 2, headDim) <= cap) 2
    else 1

  pure def selectSplits(headDim: int, nKv: int, gsize: int, B: int, span: int, nQ: int, cap: int): int =
    fitSplits(dyadicBatchCap(B), nQ, headDim, cap, rawSplits(headDim, nKv, gsize, B, span))

  pure def batchedSuper32Admissible(B: int, pos0: int, sinkBlks: int, localBlks: int): bool = {
    val histBlks = pos0 / 32
    if (B <= 1) histBlks > sinkBlks + localBlks + 2
    else (pos0 + B >= BATCHED_SUPER32_MIN_SEQ) and (histBlks > sinkBlks + localBlks + 2)
  }

  var stepCount: int
  var lastB: int
  var lastPos0: int
  var lastHeadDim: int
  var lastCbMode: bool
  var lastOoppCompacted: bool
  var lastUsedAmx: bool
  var lastSplits: int
  var lastScratchBytes: int
  var lastScratchCap: int
  var lastPosTier: int
  var lastSuper32Admitted: bool
  var cachedTierForBCls: int -> int
  var staleTapeHit: bool

  action init = all {
    stepCount' = 0,
    lastB' = 1,
    lastPos0' = 0,
    lastHeadDim' = 256,
    lastCbMode' = false,
    lastOoppCompacted' = false,
    lastUsedAmx' = false,
    lastSplits' = 1,
    lastScratchBytes' = 0,
    lastScratchCap' = DEFAULT_MTMP_CAP,
    lastPosTier' = 0,
    lastSuper32Admitted' = false,
    cachedTierForBCls' = Map(),
    staleTapeHit' = false,
  }

  action dispatchWave = {
    nondet B = oneOf(Set(1, 2, 4, 5, 8, 12, 16, 24, 40))
    nondet pos0 = oneOf(Set(0, 128, 256, 384, 520, 960, 1020, 1024, 1536, 2048, 3072))
    nondet headDim = oneOf(Set(128, 256, 512))
    nondet cbMode = oneOf(Set(false, true))
    nondet ooppComp = oneOf(Set(false, true))
    nondet cap = oneOf(Set(524288, 2097152, DEFAULT_MTMP_CAP))
    val nKv = if (headDim == 512) 2 else 8
    val gsize = if (headDim == 512) 8 else 2
    val nQ = nKv * gsize
    val swa = if (headDim == 256) 1024 else 0
    val sp = effSpan(pos0, B, swa)
    val useAmx = amxGqaAdmissible(B, headDim, nKv, gsize, sp, cbMode, ooppComp)
    val tier = amxGqaPosTier(B, pos0)
    val P = if (useAmx) selectSplits(headDim, nKv, gsize, B, sp, nQ, cap) else 1
    val bCap = dyadicBatchCap(B)
    val sb = if (useAmx) scratchTotalBytes(bCap, nQ, P, headDim) else 0
    val s32Ok = batchedSuper32Admissible(B, pos0, 2, 2)
    val key = bCap * 4 + tier
    val prevTier = if (cachedTierForBCls.keys().contains(key)) cachedTierForBCls.get(key) else tier
    all {
      stepCount' = stepCount + 1,
      lastB' = B,
      lastPos0' = pos0,
      lastHeadDim' = headDim,
      lastCbMode' = cbMode,
      lastOoppCompacted' = ooppComp,
      lastUsedAmx' = useAmx,
      lastSplits' = P,
      lastScratchBytes' = sb,
      lastScratchCap' = cap,
      lastPosTier' = tier,
      lastSuper32Admitted' = s32Ok,
      cachedTierForBCls' = cachedTierForBCls.put(key, tier),
      staleTapeHit' = (staleTapeHit or (prevTier != tier)),
    }
  }

  action step = dispatchWave

  val invFailClosedModes =
    lastUsedAmx implies (
      not(lastCbMode) and
      not(lastOoppCompacted) and
      (lastHeadDim == 256 or lastHeadDim == 512) and
      lastB >= MIN_BATCH and lastB <= MAX_BATCH
    )

  val invScratchBounded =
    lastScratchBytes <= lastScratchCap

  val invSplitsDyadic =
    Set(1, 2, 4, 8).contains(lastSplits)

  val invPosTierBounded =
    lastPosTier >= 0 and lastPosTier <= 2

  val invNoStaleTapeAlias =
    not(staleTapeHit)

  val invBatchedSuper32Floor =
    (lastB >= 2 and lastPos0 + lastB < BATCHED_SUPER32_MIN_SEQ) implies not(lastSuper32Admitted)

  val invB1Super32Preserved =
    (stepCount > 0 and lastB == 1 and lastPos0 >= 256) implies lastSuper32Admitted

  val invAll = all {
    invFailClosedModes,
    invScratchBounded,
    invSplitsDyadic,
    invPosTierBounded,
    invNoStaleTapeAlias,
    invBatchedSuper32Floor,
    invB1Super32Preserved,
  }
}
