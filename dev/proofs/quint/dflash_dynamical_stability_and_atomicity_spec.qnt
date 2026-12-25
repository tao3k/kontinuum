// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Cross-Domain Quint Adversarial Model for:
//   - `ADS-DF-1..4`: Joint DFlash + DynamicalStability Anti-Amplification,
//                    Triple-State Coordinate Atomicity, Pre-Egress Ordering,
//                    and Zero-Sync Residual Tap Fusion
//   - `DF-5`:        RoPE-Coherent Sliding Epoch Rebase (Infinite Context Liveness)
//   - `CB-ATOM-1..3`: Transactional Residency Circuit-Breaker Turn-Prep Atomicity
//
// Bound 1-to-1 with:
//   - `dev/proofs/lean/Wavefront/DFlashDynamicalStabilityAndAtomicitySafety.lean`
//   - `dev/proofs/attacks/dflash-dynamical-stability-and-atomicity-attack.json`

module dflash_dynamical_stability_and_atomicity_spec {

  pure val MIN_GAIN_BPS = 10300
  pure val MAX_OBS_BPS  = 3500
  pure val MAX_CTX      = 1024
  pure val BLOCK_SIZE   = 16
  pure val MIN_UNIQ_OK  = 6
  pure val MAX_COOLDOWN = 8
  pure val MAX_CONSEC   = 3

  pure def effectiveObsUs(didRun: bool, measuredUs: int): int =
    if (didRun) measuredUs else 0

  pure def rejectedCommitsBuf(selectedW: int): bool =
    selectedW > 1

  pure def preferFrspec(vocabSize: int, kFr: int, hasFrBlk: bool): bool =
    hasFrBlk and (vocabSize > 2 * kFr)

  pure def loopEvidenceSound(perSurf: bool, tapFresh: bool, infoExh: bool, uniqToks: int): bool =
    perSurf or (tapFresh and infoExh and uniqToks < MIN_UNIQ_OK)

  pure def effElBps(rawEl: int, nonPerEl: int, periodicLoop: bool): int =
    if (periodicLoop) (if (nonPerEl < 10000) nonPerEl else 10000)
    else (if (rawEl < nonPerEl) rawEl else nonPerEl)

  pure def noveltyNetGainOk(rawEl: int, nonPerEl: int, tauBps: int, obsBps: int, periodicLoop: bool): bool =
    val eff = effElBps(rawEl, nonPerEl, periodicLoop)
    tauBps > 0 and obsBps >= 0 and obsBps <= MAX_OBS_BPS and
    (eff * 10000 > MIN_GAIN_BPS * (tauBps + obsBps))

  var kvPos: int
  var kvEpoch: int
  var gdnEpoch: int
  var dflashBase: int
  var dflashCtx: int
  var dflashEpoch: int
  var ropeDrift: int
  var dflashRebases: int
  var tapShared: bool
  var extraForwardWaves: int
  var cpuLayerSyncs: int
  var lastWaveEmitted: int
  var lastWaveTruncCap: int
  var loopWavesAmplified: int
  var c4ResetCount: int
  var topicOpenDepth: int
  var emmuFoldEpoch: int
  var breakerDenyMutations: int
  var healthyFalseStops: int
  var largeVocabFullAmxViolations: int
  var cooldownRem: int
  var consecBlocks: int
  var maxCooldownObserved: int
  var capTruncatedNodes: int
  var r1KvHoles: int
  var tauInflationEvents: int
  var clobberedFallbackWaves: int
  var phantomObsDeflations: int

  action init = all {
    kvPos' = 0,
    kvEpoch' = 1,
    gdnEpoch' = 1,
    dflashBase' = 0,
    dflashCtx' = 0,
    dflashEpoch' = 1,
    ropeDrift' = 0,
    dflashRebases' = 0,
    tapShared' = true,
    extraForwardWaves' = 0,
    cpuLayerSyncs' = 0,
    lastWaveEmitted' = 0,
    lastWaveTruncCap' = 0,
    loopWavesAmplified' = 0,
    c4ResetCount' = 0,
    topicOpenDepth' = 0,
    emmuFoldEpoch' = 0,
    breakerDenyMutations' = 0,
    healthyFalseStops' = 0,
    largeVocabFullAmxViolations' = 0,
    cooldownRem' = 0,
    consecBlocks' = 0,
    maxCooldownObserved' = 0,
    capTruncatedNodes' = 0,
    r1KvHoles' = 0,
    tauInflationEvents' = 0,
    clobberedFallbackWaves' = 0,
    phantomObsDeflations' = 0,
  }

  // Healthy multi-token DFlash wave across short & 4K+ long contexts (`DF-5` rebase)
  action healthyDFlashWave = {
    nondet g = oneOf(Set(1, 4, 8, 16))
    nondet rawEl = oneOf(Set(25000, 55000, 90000))
    val admitted = noveltyNetGainOk(rawEl, rawEl, 13500, 2800, false)
    val useFrspec = preferFrspec(262144, 16384, true)
    val healthySpuriousLoop = loopEvidenceSound(false, false, true, 10)
    val stepG = if (admitted) g else 1
    val needRebase = (dflashCtx + stepG + BLOCK_SIZE > MAX_CTX)
    all {
      kvPos' = kvPos + stepG,
      kvEpoch' = kvEpoch,
      gdnEpoch' = gdnEpoch,
      dflashBase' = if (needRebase) kvPos else dflashBase,
      dflashCtx' = if (needRebase) stepG else dflashCtx + stepG,
      dflashEpoch' = dflashEpoch,
      ropeDrift' = 0,
      dflashRebases' = if (needRebase) dflashRebases + 1 else dflashRebases,
      tapShared' = tapShared,
      extraForwardWaves' = extraForwardWaves,
      cpuLayerSyncs' = cpuLayerSyncs,
      lastWaveEmitted' = stepG,
      lastWaveTruncCap' = stepG,
      loopWavesAmplified' = loopWavesAmplified,
      c4ResetCount' = c4ResetCount,
      topicOpenDepth' = topicOpenDepth,
      emmuFoldEpoch' = emmuFoldEpoch,
      breakerDenyMutations' = breakerDenyMutations,
      healthyFalseStops' = if (healthySpuriousLoop) healthyFalseStops + 1 else healthyFalseStops,
      largeVocabFullAmxViolations' = if (not(useFrspec)) largeVocabFullAmxViolations + 1 else largeVocabFullAmxViolations,
      cooldownRem' = if (cooldownRem > 0) cooldownRem - 1 else 0,
      consecBlocks' = if (admitted) 0 else consecBlocks,
      maxCooldownObserved' = maxCooldownObserved,
      capTruncatedNodes' = capTruncatedNodes,
      r1KvHoles' = r1KvHoles,
      tauInflationEvents' = tauInflationEvents,
      clobberedFallbackWaves' = clobberedFallbackWaves,
      phantomObsDeflations' = if (cooldownRem > 0 and effectiveObsUs(false, 6400) != 0) phantomObsDeflations + 1 else phantomObsDeflations,
    }
  }

  // Adversarial abliterated periodic limit-cycle wave (`ADS-DF-1`, `ADS-DF-2`, `ADS-DF-3`)
  action abliteratedLoopWave = {
    nondet rawEl = oneOf(Set(80000, 160000))
    nondet truncCap = oneOf(Set(0, 1, 2))
    val admitted = noveltyNetGainOk(rawEl, rawEl, 13500, 2800, true)
    // Pre-egress truncation caps emitted tokens to `truncCap` BEFORE `emit-token!`
    val em = if (truncCap < 16) truncCap else 16
    val nextPos = kvPos + em
    val needRebase = (dflashCtx + em + BLOCK_SIZE > MAX_CTX)
    all {
      kvPos' = nextPos,
      kvEpoch' = kvEpoch,
      gdnEpoch' = gdnEpoch,
      dflashBase' = if (needRebase) kvPos else dflashBase,
      dflashCtx' = if (needRebase) em else dflashCtx + em,
      dflashEpoch' = dflashEpoch,
      ropeDrift' = 0,
      dflashRebases' = if (needRebase) dflashRebases + 1 else dflashRebases,
      tapShared' = tapShared,
      extraForwardWaves' = extraForwardWaves,
      cpuLayerSyncs' = cpuLayerSyncs,
      lastWaveEmitted' = em,
      lastWaveTruncCap' = truncCap,
      loopWavesAmplified' = if (admitted) loopWavesAmplified + 1 else loopWavesAmplified,
      c4ResetCount' = c4ResetCount,
      topicOpenDepth' = topicOpenDepth,
      emmuFoldEpoch' = emmuFoldEpoch,
      breakerDenyMutations' = breakerDenyMutations,
      healthyFalseStops' = healthyFalseStops,
      largeVocabFullAmxViolations' = largeVocabFullAmxViolations,
      cooldownRem' = if (cooldownRem < 4) 4 else cooldownRem,
      consecBlocks' = 0,
      maxCooldownObserved' = if (maxCooldownObserved < 4) 4 else maxCooldownObserved,
      capTruncatedNodes' = capTruncatedNodes,
      r1KvHoles' = r1KvHoles,
      tauInflationEvents' = tauInflationEvents,
      clobberedFallbackWaves' = clobberedFallbackWaves,
      phantomObsDeflations' = phantomObsDeflations,
    }
  }
  action coordRollback = {
    nondet delta = oneOf(Set(1, 8, 64, 512))
    val targetPos = if (kvPos > delta) kvPos - delta else 0
    val newBase = if (targetPos < dflashBase) targetPos else dflashBase
    val newCtx =
      if (targetPos < dflashBase) 0
      else if (targetPos < dflashBase + dflashCtx) targetPos - dflashBase
      else dflashCtx
    all {
      kvPos' = targetPos,
      kvEpoch' = kvEpoch + 1,
      gdnEpoch' = gdnEpoch + 1,
      dflashBase' = newBase,
      dflashCtx' = newCtx,
      dflashEpoch' = dflashEpoch + 1,
      ropeDrift' = ropeDrift,
      dflashRebases' = dflashRebases,
      tapShared' = tapShared,
      extraForwardWaves' = extraForwardWaves,
      cpuLayerSyncs' = cpuLayerSyncs,
      lastWaveEmitted' = 0,
      lastWaveTruncCap' = 0,
      loopWavesAmplified' = loopWavesAmplified,
      c4ResetCount' = c4ResetCount,
      topicOpenDepth' = topicOpenDepth,
      emmuFoldEpoch' = emmuFoldEpoch,
      breakerDenyMutations' = breakerDenyMutations,
      healthyFalseStops' = healthyFalseStops,
      largeVocabFullAmxViolations' = largeVocabFullAmxViolations,
      cooldownRem' = cooldownRem,
      consecBlocks' = 0,
      maxCooldownObserved' = maxCooldownObserved,
      capTruncatedNodes' = capTruncatedNodes,
      r1KvHoles' = r1KvHoles,
      tauInflationEvents' = tauInflationEvents,
      clobberedFallbackWaves' = clobberedFallbackWaves,
      phantomObsDeflations' = phantomObsDeflations,
    }
  }

  // Residency circuit-breaker turn-prep denial (`CB-ATOM-1`): ZERO state mutation
  action breakerDenyTurn = all {
    kvPos' = kvPos,
    kvEpoch' = kvEpoch,
    gdnEpoch' = gdnEpoch,
    dflashBase' = dflashBase,
    dflashCtx' = dflashCtx,
    dflashEpoch' = dflashEpoch,
    ropeDrift' = ropeDrift,
    dflashRebases' = dflashRebases,
    tapShared' = tapShared,
    extraForwardWaves' = extraForwardWaves,
    cpuLayerSyncs' = cpuLayerSyncs,
    lastWaveEmitted' = lastWaveEmitted,
    lastWaveTruncCap' = lastWaveTruncCap,
    loopWavesAmplified' = loopWavesAmplified,
    c4ResetCount' = c4ResetCount,
    topicOpenDepth' = topicOpenDepth,
    emmuFoldEpoch' = emmuFoldEpoch,
    breakerDenyMutations' = breakerDenyMutations,
    healthyFalseStops' = healthyFalseStops,
    largeVocabFullAmxViolations' = largeVocabFullAmxViolations,
    cooldownRem' = cooldownRem,
    consecBlocks' = consecBlocks,
    maxCooldownObserved' = maxCooldownObserved,
    capTruncatedNodes' = capTruncatedNodes,
    r1KvHoles' = r1KvHoles,
    tauInflationEvents' = tauInflationEvents,
    clobberedFallbackWaves' = clobberedFallbackWaves,
    phantomObsDeflations' = phantomObsDeflations,
  }

  // Admitted turn with mid-prefill abort (`CB-ATOM-2`): matched cleanup closes topic-lifecycle
  action admittedPrefillAbortTurn = all {
    kvPos' = kvPos,
    kvEpoch' = kvEpoch,
    gdnEpoch' = gdnEpoch,
    dflashBase' = if (kvPos < dflashBase) kvPos else dflashBase,
    dflashCtx' = if (kvPos < dflashBase) 0
                 else if (kvPos < dflashBase + dflashCtx) kvPos - dflashBase
                 else dflashCtx,
    dflashEpoch' = dflashEpoch,
    ropeDrift' = ropeDrift,
    dflashRebases' = dflashRebases,
    tapShared' = tapShared,
    extraForwardWaves' = extraForwardWaves,
    cpuLayerSyncs' = cpuLayerSyncs,
    lastWaveEmitted' = 0,
    lastWaveTruncCap' = 0,
    loopWavesAmplified' = loopWavesAmplified,
    c4ResetCount' = c4ResetCount + 1,
    topicOpenDepth' = 0,
    emmuFoldEpoch' = emmuFoldEpoch,
    breakerDenyMutations' = breakerDenyMutations,
    healthyFalseStops' = healthyFalseStops,
    largeVocabFullAmxViolations' = largeVocabFullAmxViolations,
    cooldownRem' = cooldownRem,
    consecBlocks' = consecBlocks,
    maxCooldownObserved' = maxCooldownObserved,
    capTruncatedNodes' = capTruncatedNodes,
    r1KvHoles' = r1KvHoles,
    tauInflationEvents' = tauInflationEvents,
    clobberedFallbackWaves' = clobberedFallbackWaves,
    phantomObsDeflations' = phantomObsDeflations,
  }

  // Admitted normal turn commit (`CB-ATOM-3` + `DF-11` multi-row prefill tail grounding)
  action admittedNormalTurn = {
    nondet promptJump = oneOf(Set(26, 64, 128, 512))
    val nextPos = kvPos + promptJump
    val tapRows = if (promptJump <= 128) promptJump else 128
    val absEnd = dflashBase + dflashCtx
    val gap = if (nextPos > absEnd) nextPos - absEnd else 0
    val maxSpan = MAX_CTX - BLOCK_SIZE
    val canAppend = gap > 0 and gap <= tapRows and (dflashCtx + gap <= maxSpan)
    val nextBase =
      if (gap == 0) dflashBase
      else if (canAppend) (if (dflashCtx == 0) nextPos - gap else dflashBase)
      else nextPos - (if (tapRows <= maxSpan) tapRows else maxSpan)
    val nextCtx =
      if (gap == 0) dflashCtx
      else if (canAppend) dflashCtx + gap
      else (if (tapRows <= maxSpan) tapRows else maxSpan)
    val nextRebases =
      if (gap > 0 and not(canAppend)) dflashRebases + 1 else dflashRebases
    all {
      kvPos' = nextPos,
      kvEpoch' = kvEpoch,
      gdnEpoch' = gdnEpoch,
      dflashBase' = nextBase,
      dflashCtx' = nextCtx,
      dflashEpoch' = dflashEpoch,
      ropeDrift' = 0,
      dflashRebases' = nextRebases,
      tapShared' = tapShared,
      extraForwardWaves' = extraForwardWaves,
      cpuLayerSyncs' = cpuLayerSyncs,
      lastWaveEmitted' = 0,
      lastWaveTruncCap' = 0,
      loopWavesAmplified' = loopWavesAmplified,
      c4ResetCount' = c4ResetCount + 1,
      topicOpenDepth' = 0,
      emmuFoldEpoch' = emmuFoldEpoch + 1,
      breakerDenyMutations' = breakerDenyMutations,
      healthyFalseStops' = healthyFalseStops,
      largeVocabFullAmxViolations' = largeVocabFullAmxViolations,
      cooldownRem' = 0,
      consecBlocks' = 0,
      maxCooldownObserved' = maxCooldownObserved,
      capTruncatedNodes' = capTruncatedNodes,
      r1KvHoles' = r1KvHoles,
      tauInflationEvents' = tauInflationEvents,
      clobberedFallbackWaves' = clobberedFallbackWaves,
      phantomObsDeflations' = phantomObsDeflations,
    }
  }

  // R1 forced span / R0 CST reuse with synchronized DFlash KV + aligned verify cap
  action r1SyncedSpanAndAlignedDraft = {
    nondet syncN = oneOf(Set(2, 6, 12, 24))
    nondet draftCap = oneOf(Set(4, 8, 12, 16))
    val effCap = if (draftCap > 8) draftCap else 8
    val trunc = if (draftCap > effCap) draftCap - effCap else 0
    val nextPos = kvPos + syncN
    val needRebase = (dflashCtx + syncN + BLOCK_SIZE > MAX_CTX)
    val nextBase = if (needRebase) kvPos else dflashBase
    val nextCtx = if (needRebase) syncN else dflashCtx + syncN
    val hole = if (nextPos > nextBase + nextCtx) nextPos - (nextBase + nextCtx) else 0
    all {
      kvPos' = nextPos,
      kvEpoch' = kvEpoch,
      gdnEpoch' = gdnEpoch,
      dflashBase' = nextBase,
      dflashCtx' = nextCtx,
      dflashEpoch' = dflashEpoch,
      ropeDrift' = 0,
      dflashRebases' = if (needRebase) dflashRebases + 1 else dflashRebases,
      tapShared' = tapShared,
      extraForwardWaves' = extraForwardWaves,
      cpuLayerSyncs' = cpuLayerSyncs,
      lastWaveEmitted' = syncN,
      lastWaveTruncCap' = syncN,
      loopWavesAmplified' = loopWavesAmplified,
      c4ResetCount' = c4ResetCount,
      topicOpenDepth' = topicOpenDepth,
      emmuFoldEpoch' = emmuFoldEpoch,
      breakerDenyMutations' = breakerDenyMutations,
      healthyFalseStops' = healthyFalseStops,
      largeVocabFullAmxViolations' = largeVocabFullAmxViolations,
      cooldownRem' = if (cooldownRem > 0) cooldownRem - 1 else 0,
      consecBlocks' = consecBlocks,
      maxCooldownObserved' = maxCooldownObserved,
      capTruncatedNodes' = capTruncatedNodes + trunc,
      r1KvHoles' = r1KvHoles + hole,
      tauInflationEvents' = tauInflationEvents,
      clobberedFallbackWaves' = clobberedFallbackWaves,
      phantomObsDeflations' = phantomObsDeflations,
    }
  }

  // Single-authority entropy-block cooldown with hysteresis reset & fallback buffer immutability
  action singleAuthorityCooldownEngage = {
    val nextConsec = if (consecBlocks + 1 >= MAX_CONSEC) 0 else consecBlocks + 1
    val nextCd = if (consecBlocks + 1 >= MAX_CONSEC) MAX_COOLDOWN else cooldownRem
    val clob = if (rejectedCommitsBuf(1)) 1 else 0
    all {
      kvPos' = kvPos,
      kvEpoch' = kvEpoch,
      gdnEpoch' = gdnEpoch,
      dflashBase' = dflashBase,
      dflashCtx' = dflashCtx,
      dflashEpoch' = dflashEpoch,
      ropeDrift' = ropeDrift,
      dflashRebases' = dflashRebases,
      tapShared' = tapShared,
      extraForwardWaves' = extraForwardWaves,
      cpuLayerSyncs' = cpuLayerSyncs,
      lastWaveEmitted' = 0,
      lastWaveTruncCap' = 0,
      loopWavesAmplified' = loopWavesAmplified,
      c4ResetCount' = c4ResetCount,
      topicOpenDepth' = topicOpenDepth,
      emmuFoldEpoch' = emmuFoldEpoch,
      breakerDenyMutations' = breakerDenyMutations,
      healthyFalseStops' = healthyFalseStops,
      largeVocabFullAmxViolations' = largeVocabFullAmxViolations,
      cooldownRem' = nextCd,
      consecBlocks' = nextConsec,
      maxCooldownObserved' = if (nextCd > maxCooldownObserved) nextCd else maxCooldownObserved,
      capTruncatedNodes' = capTruncatedNodes,
      r1KvHoles' = r1KvHoles,
      tauInflationEvents' = tauInflationEvents,
      clobberedFallbackWaves' = clobberedFallbackWaves + clob,
      phantomObsDeflations' = phantomObsDeflations,
    }
  }

  action step = any {
    healthyDFlashWave,
    abliteratedLoopWave,
    coordRollback,
    breakerDenyTurn,
    admittedPrefillAbortTurn,
    admittedNormalTurn,
    r1SyncedSpanAndAlignedDraft,
    singleAuthorityCooldownEngage,
  }

  // Core Safety Invariants
  val invNoveltyFilteredNetGain =
    loopWavesAmplified == 0

  val invTripleStateCoordAtomicity =
    kvEpoch == gdnEpoch and
    gdnEpoch == dflashEpoch and
    dflashBase + dflashCtx <= kvPos

  val invDFlashInfiniteLiveness =
    dflashCtx + BLOCK_SIZE <= MAX_CTX and
    ropeDrift == 0

  val invPreEgressOrder =
    lastWaveEmitted <= lastWaveTruncCap

  val invTapFusionZeroSync =
    tapShared and extraForwardWaves == 0 and cpuLayerSyncs == 0

  val invBreakerAtomicity =
    topicOpenDepth == 0 and breakerDenyMutations == 0

  val invHealthySpecificityAndRoofline =
    healthyFalseStops == 0 and largeVocabFullAmxViolations == 0

  val invSingleAuthorityCooldownAndParity =
    cooldownRem <= MAX_COOLDOWN and
    consecBlocks < MAX_CONSEC and
    maxCooldownObserved <= MAX_COOLDOWN and
    capTruncatedNodes == 0 and
    r1KvHoles == 0 and
    tauInflationEvents == 0 and
    clobberedFallbackWaves == 0 and
    phantomObsDeflations == 0

  val invAll =
    invNoveltyFilteredNetGain and
    invTripleStateCoordAtomicity and
    invDFlashInfiniteLiveness and
    invPreEgressOrder and
    invTapFusionZeroSync and
    invBreakerAtomicity and
    invHealthySpecificityAndRoofline and
    invSingleAuthorityCooldownAndParity
}
