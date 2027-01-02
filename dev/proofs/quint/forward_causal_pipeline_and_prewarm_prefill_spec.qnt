// Forward-Causal Async Pipeline, Phase-Boundary Observer Reset, and
// Prewarm-Aligned Multi-Turn Small-Delta Prefill Specification
// (`dev/proofs/quint/forward_causal_pipeline_and_prewarm_prefill_spec.qnt`).
//
// Bound 1-to-1 with:
//   - Lean 4: `dev/proofs/lean/ShannonEntropyBpat/ForwardCausalPipelineAndPrewarmPrefillLaw.lean`
//   - Code:   `std/decoding/core-laws.ss`,
//             `runtime/residency/features/idwr-mesh/turn-stability-stepper.ss`,
//             `runtime/residency/features/idwr-mesh/actor-wave-pipeline-runner.ss`,
//             `reasoning/causal-stability/features/cjk-stability/objects.ss`,
//             `models/mtl-graph/dsl.ss`

module forward_causal_pipeline_and_prewarm_prefill_spec {

  pure def maxInt(a: int, b: int): int =
    if (a >= b) a else b

  pure def effectiveStabilityCapN(allowRetro: bool, veto: bool, nAcc: int): int =
    if (allowRetro and veto and nAcc > 1) 1 else nAcc

  pure def effectiveStabilityDrop(allowRetro: bool, veto: bool, nAcc: int): int =
    nAcc - effectiveStabilityCapN(allowRetro, veto, nAcc)

  pure def asyncRollbackRewindLen(allowRetro: bool, drop: int): int =
    if (allowRetro) drop else 0

  pure def paragraphLoopEffectiveMinMatch(baseMin: int, suffixHasCjk: bool): int =
    val b = maxInt(8, baseMin)
    if (suffixHasCjk) b else maxInt(24, 2 * b)

  pure def isPrewarmedInRamWidth(w: int): bool =
    (1 <= w and w <= 8) or w == 12 or w == 16

  pure def prewarmSmallSub16(n: int): List[int] =
    if (n <= 0) List()
    else if (n <= 8 or n == 12 or n == 16) List(n)
    else List(8, n - 8)

  pure def prewarmAlignedSmallDeltaChunks(inramStrided: bool, n: int): List[int] =
    if (n <= 0) List()
    else if (not(inramStrided) or n >= 32) List(n)
    else if (n <= 16) prewarmSmallSub16(n)
    else concat(List(16), prewarmSmallSub16(n - 16))

  pure def sumChunks(xs: List[int]): int =
    xs.foldl(0, (acc, x) => acc + x)

  pure def allChunksPrewarmed(xs: List[int]): bool =
    xs.foldl(true, (ok, x) => ok and isPrewarmedInRamWidth(x))

  // ---- Mutable Pipeline & Multi-Turn State ----
  var kvPos: int
  var dflashPos: int
  var emittedPos: int
  var inflightQueue: List[int]
  var inThink: bool
  var cobsTailLen: int
  var totalDropped: int
  var staleRewinds: int
  var codeFalseVetoes: int
  var prefillColdMisses: int
  var prefillTokenDrift: int
  var lastChunkCount: int

  pure def sumQueue(q: List[int]): int =
    q.foldl(0, (acc, x) => acc + x)

  action init = all {
    kvPos' = 0,
    dflashPos' = 0,
    emittedPos' = 0,
    inflightQueue' = List(),
    inThink' = true,
    cobsTailLen' = 0,
    totalDropped' = 0,
    staleRewinds' = 0,
    codeFalseVetoes' = 0,
    prefillColdMisses' = 0,
    prefillTokenDrift' = 0,
    lastChunkCount' = 0,
  }

  // Turn entry prefill delta (`n in 1..31`) on In-RAM Strided backend.
  action prefillSmallDelta = {
    nondet n = oneOf(1.to(31))
    val chunks = prewarmAlignedSmallDeltaChunks(true, n)
    val cSum = sumChunks(chunks)
    val cold = if (allChunksPrewarmed(chunks)) 0 else 1
    all {
      length(inflightQueue) == 0,
      kvPos' = kvPos + cSum,
      dflashPos' = dflashPos + cSum,
      emittedPos' = emittedPos + cSum,
      inflightQueue' = inflightQueue,
      inThink' = true,
      cobsTailLen' = 0,
      totalDropped' = totalDropped,
      staleRewinds' = staleRewinds,
      codeFalseVetoes' = codeFalseVetoes,
      prefillColdMisses' = prefillColdMisses + cold,
      prefillTokenDrift' = prefillTokenDrift + (if (cSum == n) 0 else 1),
      lastChunkCount' = length(chunks),
    }
  }

  // Stage 1 GPU Feeder commits `nAcc in 1..8` tokens to KV + DFlash and pushes to ring-12.
  action stage1CommitWave = {
    nondet nAcc = oneOf(1.to(8))
    all {
      length(inflightQueue) < 4,
      kvPos' = kvPos + nAcc,
      dflashPos' = dflashPos + nAcc,
      emittedPos' = emittedPos,
      inflightQueue' = append(inflightQueue, nAcc),
      inThink' = inThink,
      cobsTailLen' = cobsTailLen,
      totalDropped' = totalDropped,
      staleRewinds' = staleRewinds,
      codeFalseVetoes' = codeFalseVetoes,
      prefillColdMisses' = prefillColdMisses,
      prefillTokenDrift' = prefillTokenDrift,
      lastChunkCount' = lastChunkCount,
    }
  }

  // Stage 2 Stability evaluates the oldest wave in ring-12 under forward-causal async mode.
  action stage2EvaluateWave = {
    nondet veto = oneOf(Set(false, true))
    nondet phaseExited = oneOf(Set(false, true))
    nondet codeMatchLen = oneOf(Set(10, 14, 18, 23, 24, 30))
    val nAcc = if (length(inflightQueue) > 0) head(inflightQueue) else 0
    val capN = effectiveStabilityCapN(false, veto, nAcc)
    val drop = effectiveStabilityDrop(false, veto, nAcc)
    val rewind = asyncRollbackRewindLen(false, drop)
    val asciiThr = paragraphLoopEffectiveMinMatch(10, false)
    val falseVeto = if (codeMatchLen <= 23 and codeMatchLen >= asciiThr) 1 else 0
    val nextCobs = if (inThink and phaseExited) 0 else min(256, cobsTailLen + capN)
    all {
      length(inflightQueue) > 0,
      kvPos' = kvPos - rewind,
      dflashPos' = dflashPos - rewind,
      emittedPos' = emittedPos + capN,
      inflightQueue' = tail(inflightQueue),
      inThink' = if (inThink and phaseExited) false else inThink,
      cobsTailLen' = nextCobs,
      totalDropped' = totalDropped + drop,
      staleRewinds' = staleRewinds + rewind,
      codeFalseVetoes' = codeFalseVetoes + falseVeto,
      prefillColdMisses' = prefillColdMisses,
      prefillTokenDrift' = prefillTokenDrift,
      lastChunkCount' = lastChunkCount,
    }
  }

  pure def min(a: int, b: int): int = if (a <= b) a else b

  action step = any {
    prefillSmallDelta,
    stage1CommitWave,
    stage2EvaluateWave,
  }

  // ---- Safety & Conservation Invariants ----
  val invZeroSchizophrenia =
    emittedPos + sumQueue(inflightQueue) == kvPos and totalDropped == 0

  val invDflashPosCoherent =
    dflashPos == kvPos and staleRewinds == 0

  val invCodeHeaderProtected =
    codeFalseVetoes == 0 and
    paragraphLoopEffectiveMinMatch(10, false) >= 24 and
    paragraphLoopEffectiveMinMatch(10, true) == 10

  val invSmallDeltaZeroCold =
    prefillColdMisses == 0 and prefillTokenDrift == 0 and lastChunkCount <= 3

  val invAll =
    invZeroSchizophrenia and
    invDflashPosCoherent and
    invCodeHeaderProtected and
    invSmallDeltaZeroCold
}
