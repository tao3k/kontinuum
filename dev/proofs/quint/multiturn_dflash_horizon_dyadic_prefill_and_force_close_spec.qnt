// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for:
//   1. Complete Power-of-Two Dyadic Prefill Decomposition & Split-K Horizon Closure
//   2. Budget-Preserving Multi-Turn DFlash Context Horizon (`max-ctx` up to `4096`)
//   3. Single-Authority Force-Close Certificate Tri-Parity & Zero-Overshoot DFlash Rollback

module multiturn_dflash_horizon_dyadic_prefill_and_force_close_spec {

  pure def isDyadicWidth(w: int): bool =
    Set(1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048).contains(w)

  pure def dyadicFloorPow2(x: int): int =
    if (x >= 2048) 2048
    else if (x >= 1024) 1024
    else if (x >= 512) 512
    else if (x >= 256) 256
    else if (x >= 128) 128
    else if (x >= 64) 64
    else if (x >= 32) 32
    else if (x >= 16) 16
    else if (x >= 8) 8
    else if (x >= 4) 4
    else if (x >= 2) 2
    else if (x >= 1) 1
    else 0

  pure def dyadicSplitK(seqLen: int): int =
    if (seqLen < 256) 1
    else if (seqLen < 512) 2
    else if (seqLen < 1024) 4
    else if (seqLen < 2048) 8
    else 16

  pure def dflashKvMib(ctx: int, kvBytesPerTok: int): int =
    (ctx * kvBytesPerTok + 1048575) / 1048576

  pure def dflashEffectiveMaxCtx(
      reqMaxCtx: int, ramLimMb: int, baseNoKvMb: int,
      kvBytesPerTok: int, frTargetMb: int): int = {
    val base = if (reqMaxCtx < 64) 64 else if (reqMaxCtx > 4096) 4096 else reqMaxCtx
    val fits4096 = (baseNoKvMb + dflashKvMib(4096, kvBytesPerTok) + frTargetMb <= ramLimMb)
    val fits2048 = (baseNoKvMb + dflashKvMib(2048, kvBytesPerTok) + frTargetMb <= ramLimMb)
    if (kvBytesPerTok <= 0) base
    else if (fits4096) (if (base > 4096) base else 4096)
    else if (fits2048) (if (base > 2048) base else 2048)
    else base
  }

  // State variables
  var prewarmSplitKs: Set[int]
  var prewarmWidths: Set[int]
  var prefillMisses: int
  var nonDyadicChunkSeen: bool

  var ramLimMb: int
  var baseNoKvMb: int
  var kvBytesPerTok: int
  var frTargetMb: int
  var maxCtx: int
  var shortlistShrunk: bool
  var ramExceeded: bool

  var kvPos: int
  var dflashBasePos: int
  var dflashCtxLen: int
  var dflashRebases: int

  var cbOwned: bool
  var inProtectedSpan: bool
  var bridgeEffRank: int
  var pdrvRank: int
  var thinkClosed: bool

  action init = all {
    prewarmSplitKs' = Set(0, 256, 520, 1088, 2048).map(p => dyadicSplitK(p)),
    prewarmWidths' = Set(1, 2, 4, 8, 16, 32, 64, 128, 256, 512),
    prefillMisses' = 0,
    nonDyadicChunkSeen' = false,

    ramLimMb' = 512,
    baseNoKvMb' = 253,
    kvBytesPerTok' = 20480,
    frTargetMb' = 134,
    maxCtx' = dflashEffectiveMaxCtx(1024, 512, 253, 20480, 134),
    shortlistShrunk' = false,
    ramExceeded' = false,

    kvPos' = 0,
    dflashBasePos' = 0,
    dflashCtxLen' = 0,
    dflashRebases' = 0,

    cbOwned' = true,
    inProtectedSpan' = true,
    bridgeEffRank' = 1,
    pdrvRank' = 1,
    thinkClosed' = false,
  }

  // Step 1: Execute one dyadic prefill step for an arbitrary delta `delta in {14, 22, 27, 50, 79, 268, 467}`.
  action stepDyadicPrefill = {
    nondet delta = oneOf(Set(14, 22, 27, 50, 79, 268, 467))
    nondet startPos = oneOf(Set(0, 59, 108, 377, 549, 603, 1200, 2200))
    val c = dyadicFloorPow2(if (delta <= 512) delta else 512)
    val sk = dyadicSplitK(startPos + c)
    val hit = prewarmSplitKs.contains(sk) and prewarmWidths.contains(c)
    all {
      nonDyadicChunkSeen' = (nonDyadicChunkSeen or (not(isDyadicWidth(c)))),
      prefillMisses' = prefillMisses + (if (hit) 0 else 1),
      prewarmSplitKs' = prewarmSplitKs,
      prewarmWidths' = prewarmWidths,
      ramLimMb' = ramLimMb,
      baseNoKvMb' = baseNoKvMb,
      kvBytesPerTok' = kvBytesPerTok,
      frTargetMb' = frTargetMb,
      maxCtx' = maxCtx,
      shortlistShrunk' = shortlistShrunk,
      ramExceeded' = ramExceeded,
      kvPos' = kvPos,
      dflashBasePos' = dflashBasePos,
      dflashCtxLen' = dflashCtxLen,
      dflashRebases' = dflashRebases,
      cbOwned' = cbOwned,
      inProtectedSpan' = inProtectedSpan,
      bridgeEffRank' = bridgeEffRank,
      pdrvRank' = pdrvRank,
      thinkClosed' = thinkClosed,
    }
  }

  // Step 2: Re-evaluate DFlash horizon across diverse host RAM envelopes (`256..768 MiB`).
  action stepSelectHorizon = {
    nondet lim = oneOf(Set(384, 448, 512, 640))
    val eff = dflashEffectiveMaxCtx(1024, lim, baseNoKvMb, kvBytesPerTok, frTargetMb)
    val totalMb = baseNoKvMb + dflashKvMib(eff, kvBytesPerTok) + frTargetMb
    val upgraded = eff > 1024
    all {
      ramLimMb' = lim,
      maxCtx' = eff,
      shortlistShrunk' = (shortlistShrunk or (upgraded and totalMb > lim)),
      ramExceeded' = (ramExceeded or (upgraded and totalMb > lim)),
      prewarmSplitKs' = prewarmSplitKs,
      prewarmWidths' = prewarmWidths,
      prefillMisses' = prefillMisses,
      nonDyadicChunkSeen' = nonDyadicChunkSeen,
      baseNoKvMb' = baseNoKvMb,
      kvBytesPerTok' = kvBytesPerTok,
      frTargetMb' = frTargetMb,
      kvPos' = kvPos,
      dflashBasePos' = dflashBasePos,
      dflashCtxLen' = dflashCtxLen,
      dflashRebases' = dflashRebases,
      cbOwned' = cbOwned,
      inProtectedSpan' = inProtectedSpan,
      bridgeEffRank' = bridgeEffRank,
      pdrvRank' = pdrvRank,
      thinkClosed' = thinkClosed,
    }
  }

  // Step 3: Multi-turn thinking + decode + quiescent excise under active `maxCtx`.
  action stepMultiturnDecodeAndExcise = {
    nondet addToks = oneOf(Set(128, 256, 384))
    val nextPos = kvPos + addToks
    val willRebase = (dflashCtxLen + addToks + 16 > maxCtx)
    val nextBase = if (willRebase) nextPos else dflashBasePos
    val nextCtx = if (willRebase) 0 else (dflashCtxLen + addToks)
    all {
      nextPos <= 2400,
      kvPos' = nextPos,
      dflashBasePos' = nextBase,
      dflashCtxLen' = nextCtx,
      dflashRebases' = dflashRebases + (if (willRebase) 1 else 0),
      prewarmSplitKs' = prewarmSplitKs,
      prewarmWidths' = prewarmWidths,
      prefillMisses' = prefillMisses,
      nonDyadicChunkSeen' = nonDyadicChunkSeen,
      ramLimMb' = ramLimMb,
      baseNoKvMb' = baseNoKvMb,
      kvBytesPerTok' = kvBytesPerTok,
      frTargetMb' = frTargetMb,
      maxCtx' = maxCtx,
      shortlistShrunk' = shortlistShrunk,
      ramExceeded' = ramExceeded,
      cbOwned' = cbOwned,
      inProtectedSpan' = inProtectedSpan,
      bridgeEffRank' = bridgeEffRank,
      pdrvRank' = pdrvRank,
      thinkClosed' = thinkClosed,
    }
  }

  // Step 4: Force-close thinking boundary with single-authority bridge transition + overshoot sync.
  action stepForceCloseWithOvershoot = {
    nondet overshoot = oneOf(Set(0, 3, 5, 10))
    val curKv = kvPos + overshoot
    val curDfAbs = dflashBasePos + dflashCtxLen + overshoot
    val rewoundPos = kvPos
    // Both KV and DFlash roll back together to `rewoundPos`, then forced close (+1) grounds cleanly.
    val postClosePos = rewoundPos + 1
    val nextCtx = if (postClosePos >= dflashBasePos) (postClosePos - dflashBasePos) else 0
    val notifyBridge = (not(thinkClosed))
    val nextProtected = if (notifyBridge) false else inProtectedSpan
    val nextBridgeRank = if (notifyBridge) 0 else bridgeEffRank
    val nextPdrvRank = if (cbOwned) nextBridgeRank else 0
    all {
      not(thinkClosed),
      curKv >= rewoundPos,
      curDfAbs >= rewoundPos,
      postClosePos + 16 <= maxCtx,
      kvPos' = postClosePos,
      dflashCtxLen' = nextCtx,
      thinkClosed' = true,
      inProtectedSpan' = nextProtected,
      bridgeEffRank' = nextBridgeRank,
      pdrvRank' = nextPdrvRank,
      prewarmSplitKs' = prewarmSplitKs,
      prewarmWidths' = prewarmWidths,
      prefillMisses' = prefillMisses,
      nonDyadicChunkSeen' = nonDyadicChunkSeen,
      ramLimMb' = ramLimMb,
      baseNoKvMb' = baseNoKvMb,
      kvBytesPerTok' = kvBytesPerTok,
      frTargetMb' = frTargetMb,
      maxCtx' = maxCtx,
      shortlistShrunk' = shortlistShrunk,
      ramExceeded' = ramExceeded,
      dflashBasePos' = dflashBasePos,
      dflashRebases' = dflashRebases,
      cbOwned' = cbOwned,
    }
  }

  // Step 5: Start a fresh thinking turn (re-enter protected span).
  action stepStartNewTurn = all {
    thinkClosed,
    thinkClosed' = false,
    inProtectedSpan' = true,
    bridgeEffRank' = 1,
    pdrvRank' = 1,
    prewarmSplitKs' = prewarmSplitKs,
    prewarmWidths' = prewarmWidths,
    prefillMisses' = prefillMisses,
    nonDyadicChunkSeen' = nonDyadicChunkSeen,
    ramLimMb' = ramLimMb,
    baseNoKvMb' = baseNoKvMb,
    kvBytesPerTok' = kvBytesPerTok,
    frTargetMb' = frTargetMb,
    maxCtx' = maxCtx,
    shortlistShrunk' = shortlistShrunk,
    ramExceeded' = ramExceeded,
    kvPos' = kvPos,
    dflashBasePos' = dflashBasePos,
    dflashCtxLen' = dflashCtxLen,
    dflashRebases' = dflashRebases,
    cbOwned' = cbOwned,
  }

  action step = any {
    stepDyadicPrefill,
    stepSelectHorizon,
    stepMultiturnDecodeAndExcise,
    stepForceCloseWithOvershoot,
    stepStartNewTurn,
  }

  // Safety invariants
  val invZeroPrefillMiss = (prefillMisses == 0) and (not(nonDyadicChunkSeen))
  val invHorizonBudgetPreserved = (maxCtx >= 64) and (maxCtx <= 4096) and (not(shortlistShrunk)) and (not(ramExceeded))
  val invTriParityAlways = (not(cbOwned)) or (bridgeEffRank == pdrvRank)
  val invPostForceCloseUnprotected = (not(thinkClosed)) or (not(inProtectedSpan))
  val invDflashNoOvershootDrift = (dflashBasePos + dflashCtxLen <= kvPos)

  val invAll =
    invZeroPrefillMiss and
    invHorizonBudgetPreserved and
    invTriParityAlways and
    invPostForceCloseUnprotected and
    invDflashNoOvershootDrift
}
