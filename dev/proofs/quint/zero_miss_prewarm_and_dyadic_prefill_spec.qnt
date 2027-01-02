// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine specification for Complete Zero-Miss Prewarm & Dyadic
// Small-Delta Closure:
//   - Section 1: Dyadic small-delta partition (`{16, 8, 4, 2, 1}` exact sum, <= 5 chunks)
//   - Section 2: Prefill (`lm = false`) & `B = 1` pruner body-only (`opEnd = nops - 1`) ind-cache closure
//   - Section 3: Super32/Split-K mode-tagged shortlist prewarm alignment across `{0, 256, 1088}`

module zero_miss_prewarm_and_dyadic_prefill_spec {

  pure def dyadicChunks(inram: bool, n: int): List[int] =
    if (n <= 0) List()
    else if (not(inram) or n >= 32) List(n)
    else {
      val b16 = if (n >= 16) List(16) else List()
      val r16 = if (n >= 16) n - 16 else n
      val b8  = if (r16 >= 8) List(8) else List()
      val r8  = if (r16 >= 8) r16 - 8 else r16
      val b4  = if (r8 >= 4) List(4) else List()
      val r4  = if (r8 >= 4) r8 - 4 else r8
      val b2  = if (r4 >= 2) List(2) else List()
      val r2  = if (r4 >= 2) r4 - 2 else r4
      val b1  = if (r2 >= 1) List(1) else List()
      b16.concat(b8).concat(b4).concat(b2).concat(b1)
    }

  pure def listSum(xs: List[int]): int =
    xs.foldl(0, (acc, x) => acc + x)

  pure def isDyadicPrewarmed(w: int): bool =
    w == 1 or w == 2 or w == 4 or w == 8 or w == 16

  pure def allDyadicPrewarmed(xs: List[int]): bool =
    xs.foldl(true, (acc, x) => acc and isDyadicPrewarmed(x))

  pure def inramIndCachePrefillWidth(inram: bool, w: int): bool =
    inram and isDyadicPrewarmed(w)

  pure def inramIndCacheB1PrunerAdmissible(inram: bool, nops: int): bool =
    inram and nops > 1

  pure def expectedRwTag(cs32Active: bool, pos: int): int =
    if (not(cs32Active)) 0
    else if (pos >= 1024) 2
    else if (pos >= 128) 1
    else 0

  pure def compiledShortlistRwTag(cs32Active: bool, modeTagWrapped: bool, pos: int): int =
    if (not(modeTagWrapped) or not(cs32Active)) 0
    else if (pos >= 1024) 2
    else if (pos >= 128) 1
    else 0

  pure def prefillEffectiveCertRank(lm: bool, opEnd: int, nops: int, rawRank: int): int =
    if (not(lm) and opEnd == nops) 2 else rawRank

  pure def prefillKeyAligned(prewarmLin: bool, lm: bool, opEnd: int, nops: int, rawRank: int): bool =
    prewarmLin and prefillEffectiveCertRank(lm, opEnd, nops, rawRank) == 2

  var inram: bool
  var cs32Active: bool
  var nops: int
  var prefillColdMisses: int
  var prunerColdMisses: int
  var shortlistColdMisses: int
  var lastDeltaN: int
  var lastChunkSum: int
  var lastChunkCount: int
  var lastPos: int

  action init = all {
    inram' = true,
    cs32Active' = true,
    nops' = 180,
    prefillColdMisses' = 0,
    prunerColdMisses' = 0,
    shortlistColdMisses' = 0,
    lastDeltaN' = 0,
    lastChunkSum' = 0,
    lastChunkCount' = 0,
    lastPos' = 0,
  }

  action stepSmallDeltaPrefill = {
    nondet ir = Set(true, false).oneOf()
    nondet dn = 1.to(31).oneOf()
    nondet staleRank = Set(0, 1, 2).oneOf()
    val chunks = dyadicChunks(ir, dn)
    val csum = listSum(chunks)
    val keyOk = prefillKeyAligned(true, false, nops, nops, staleRank)
    val miss = if (ir and (not(allDyadicPrewarmed(chunks)) or not(keyOk))) 1 else 0
    all {
      inram' = ir,
      cs32Active' = cs32Active,
      nops' = nops,
      prefillColdMisses' = prefillColdMisses + miss,
      prunerColdMisses' = prunerColdMisses,
      shortlistColdMisses' = shortlistColdMisses,
      lastDeltaN' = dn,
      lastChunkSum' = csum,
      lastChunkCount' = chunks.length(),
      lastPos' = lastPos,
    }
  }

  action stepB1PrunerWave = {
    nondet ir = Set(true, false).oneOf()
    nondet opCnt = Set(2, 64, 180).oneOf()
    val adm = inramIndCacheB1PrunerAdmissible(ir, opCnt)
    val bodyEnd = opCnt - 1
    val miss = if (ir and not(adm and bodyEnd >= 1 and bodyEnd < opCnt)) 1 else 0
    all {
      inram' = ir,
      cs32Active' = cs32Active,
      nops' = opCnt,
      prefillColdMisses' = prefillColdMisses,
      prunerColdMisses' = prunerColdMisses + miss,
      shortlistColdMisses' = shortlistColdMisses,
      lastDeltaN' = lastDeltaN,
      lastChunkSum' = lastChunkSum,
      lastChunkCount' = lastChunkCount,
      lastPos' = lastPos,
    }
  }

  action stepShortlistWave = {
    nondet cs = Set(true, false).oneOf()
    nondet pos = Set(0, 64, 128, 256, 512, 1024, 1088, 2048).oneOf()
    val compiled = compiledShortlistRwTag(cs, true, pos)
    val expected = expectedRwTag(cs, pos)
    val miss = if (compiled != expected) 1 else 0
    all {
      inram' = inram,
      cs32Active' = cs,
      nops' = nops,
      prefillColdMisses' = prefillColdMisses,
      prunerColdMisses' = prunerColdMisses,
      shortlistColdMisses' = shortlistColdMisses + miss,
      lastDeltaN' = lastDeltaN,
      lastChunkSum' = lastChunkSum,
      lastChunkCount' = lastChunkCount,
      lastPos' = pos,
    }
  }

  action step = any {
    stepSmallDeltaPrefill,
    stepB1PrunerWave,
    stepShortlistWave,
  }

  val invExactSum = lastChunkSum == lastDeltaN
  val invChunkBound = lastChunkCount <= 5
  val invZeroPrefillMisses = prefillColdMisses == 0
  val invZeroPrunerMisses = prunerColdMisses == 0
  val invZeroShortlistMisses = shortlistColdMisses == 0
  val invAll = invExactSum and invChunkBound and invZeroPrefillMisses and invZeroPrunerMisses and invZeroShortlistMisses
}
