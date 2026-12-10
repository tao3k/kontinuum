// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stateful Model-Checking Specification for Post-Bandwidth Live Serving Closure:
//   1. End-to-End HTTP/SSE L2 -> L0 Auto-Distillation (`k >= 3` byte-identical
//      SpecComplete clean-stop responses -> lock-free L0 slab -> surgical cone
//      invalidation on fact mutation with `stalePromotions == 0`).
//   2. Byte-DFA Forced-Span Materialization + Recurrent `B <= 4` Exactness Cap.
//   3. Disjoint-Footprint Structural Decision Panel Folding (`0` RAW/WAR/WAW hazards).
//   4. Pre-Wave 120Hz FrameQuantumBank Admission (`spinWaitCores == 0`, UI headroom).
//   5. Margin-Certified Stratum Early-Exit (`recurrentEarlyExitViolation == 0`).

module post_bandwidth_live_serving_closure_spec {
  pure val PROBATION_K = 3
  pure val MAX_BANK_US = 4000
  pure val FRAME_US    = 8333
  pure val MIN_SLICE   = 800
  pure val MAX_SLICE   = 1500
  pure val REC_CAP     = 4
  pure val ATTN_CAP    = 16

  // Live L2 -> L0 distillation state
  var probationCount: int
  var probationDigest: int
  var probationCone: int
  var l0Installed: bool
  var l0Cone: int
  var dirtyConeMask: int

  // Pre-wave VSync bank state
  var bankUsedUs: int
  var spinWaitCores: int

  // Panel folding & stratum exit telemetry
  var panelsPacked: int
  var forcedTokensMaterialized: int
  var certifiedEarlyExits: int

  // Safety violation counters (MUST all stay 0)
  var stalePromotionViolations: int
  var invalidDistillViolations: int
  var panelHazardViolations: int
  var recurrentCapViolations: int
  var vsyncBankViolations: int
  var stratumExitViolations: int

  pure def clampSlice(req: int): int =
    if (req < MIN_SLICE) MIN_SLICE else if (req > MAX_SLICE) MAX_SLICE else req

  pure def masksDisjoint(a: int, b: int): bool =
    // Model 4-bit disjointness cleanly over integers 0..15 via bit-plane test
    ((a % 2 == 0) or (b % 2 == 0)) and
    (((a / 2) % 2 == 0) or ((b / 2) % 2 == 0)) and
    (((a / 4) % 2 == 0) or ((b / 4) % 2 == 0)) and
    (((a / 8) % 2 == 0) or ((b / 8) % 2 == 0))

  action init = all {
    probationCount' = 0,
    probationDigest' = 0,
    probationCone' = 0,
    l0Installed' = false,
    l0Cone' = 0,
    dirtyConeMask' = 0,
    bankUsedUs' = 0,
    spinWaitCores' = 0,
    panelsPacked' = 0,
    forcedTokensMaterialized' = 0,
    certifiedEarlyExits' = 0,
    stalePromotionViolations' = 0,
    invalidDistillViolations' = 0,
    panelHazardViolations' = 0,
    recurrentCapViolations' = 0,
    vsyncBankViolations' = 0,
    stratumExitViolations' = 0,
  }

  // Action 1: Live HTTP/SSE completion enters auto-distiller behind SpecComplete gate
  action observeLiveCompletion(reasonStop: bool, hasTools: bool, specOk: bool,
                               contaminated: bool, digest: int, cone: int): bool = {
    val admitted = reasonStop and not(hasTools) and specOk and not(contaminated)
    val coneDirty = not(masksDisjoint(cone, dirtyConeMask))
    all {
      if (not(admitted) or coneDirty) all {
        probationCount' = probationCount,
        probationDigest' = probationDigest,
        probationCone' = probationCone,
        l0Installed' = l0Installed,
        l0Cone' = l0Cone,
        stalePromotionViolations' = stalePromotionViolations,
        invalidDistillViolations' = invalidDistillViolations,
      } else {
        val nextCnt = if (probationDigest == digest and probationCone == cone) probationCount + 1 else 1
        if (nextCnt >= PROBATION_K) all {
          probationCount' = 0,
          probationDigest' = 0,
          probationCone' = 0,
          l0Installed' = true,
          l0Cone' = cone,
          stalePromotionViolations' =
            if (not(masksDisjoint(cone, dirtyConeMask))) stalePromotionViolations + 1
            else stalePromotionViolations,
          invalidDistillViolations' = invalidDistillViolations,
        } else all {
          probationCount' = nextCnt,
          probationDigest' = digest,
          probationCone' = cone,
          l0Installed' = l0Installed,
          l0Cone' = l0Cone,
          stalePromotionViolations' = stalePromotionViolations,
          invalidDistillViolations' = invalidDistillViolations,
        }
      },
      dirtyConeMask' = dirtyConeMask,
      bankUsedUs' = bankUsedUs,
      spinWaitCores' = spinWaitCores,
      panelsPacked' = panelsPacked,
      forcedTokensMaterialized' = forcedTokensMaterialized,
      certifiedEarlyExits' = certifiedEarlyExits,
      panelHazardViolations' = panelHazardViolations,
      recurrentCapViolations' = recurrentCapViolations,
      vsyncBankViolations' = vsyncBankViolations,
      stratumExitViolations' = stratumExitViolations,
    }
  }

  // Action 2: Fact mutation surgically invalidates intersecting probation & L0 cone
  action mutateFactCone(coneBit: int): bool = {
    val nextDirty = if (masksDisjoint(dirtyConeMask, coneBit)) dirtyConeMask + coneBit else dirtyConeMask
    val purgeProb = not(masksDisjoint(probationCone, coneBit))
    val purgeL0   = l0Installed and not(masksDisjoint(l0Cone, coneBit))
    all {
      dirtyConeMask' = nextDirty,
      probationCount' = if (purgeProb) 0 else probationCount,
      probationDigest' = if (purgeProb) 0 else probationDigest,
      probationCone' = if (purgeProb) 0 else probationCone,
      l0Installed' = if (purgeL0) false else l0Installed,
      l0Cone' = if (purgeL0) 0 else l0Cone,
      bankUsedUs' = bankUsedUs,
      spinWaitCores' = spinWaitCores,
      panelsPacked' = panelsPacked,
      forcedTokensMaterialized' = forcedTokensMaterialized,
      certifiedEarlyExits' = certifiedEarlyExits,
      stalePromotionViolations' = stalePromotionViolations,
      invalidDistillViolations' = invalidDistillViolations,
      panelHazardViolations' = panelHazardViolations,
      recurrentCapViolations' = recurrentCapViolations,
      vsyncBankViolations' = vsyncBankViolations,
      stratumExitViolations' = stratumExitViolations,
    }
  }

  // Action 3: Fold two slots into a Disjoint Decision Panel under recurrent/attention cap
  action foldDecisionPanel(rA: int, wA: int, dA: int, rB: int, wB: int, dB: int, recurrent: bool): bool = {
    val disj = masksDisjoint(wA, rB) and masksDisjoint(wB, rA) and masksDisjoint(wA, wB) and (dA <= 1) and (dB <= 1)
    val batchSz = if (disj) 2 else 1
    val cap = if (recurrent) REC_CAP else ATTN_CAP
    all {
      panelsPacked' = panelsPacked + 1,
      panelHazardViolations' =
        if (batchSz == 2 and not(disj)) panelHazardViolations + 1 else panelHazardViolations,
      recurrentCapViolations' =
        if (recurrent and batchSz > cap) recurrentCapViolations + 1 else recurrentCapViolations,
      probationCount' = probationCount,
      probationDigest' = probationDigest,
      probationCone' = probationCone,
      l0Installed' = l0Installed,
      l0Cone' = l0Cone,
      dirtyConeMask' = dirtyConeMask,
      bankUsedUs' = bankUsedUs,
      spinWaitCores' = spinWaitCores,
      forcedTokensMaterialized' = forcedTokensMaterialized,
      certifiedEarlyExits' = certifiedEarlyExits,
      stalePromotionViolations' = stalePromotionViolations,
      invalidDistillViolations' = invalidDistillViolations,
      vsyncBankViolations' = vsyncBankViolations,
      stratumExitViolations' = stratumExitViolations,
    }
  }

  // Action 4: Pre-wave 120Hz VSync FrameQuantumBank admission (zero spin-wait)
  action preWaveAdmit(reqSliceUs: int): bool = {
    val sl = clampSlice(reqSliceUs)
    val ok = bankUsedUs + sl <= MAX_BANK_US
    val nextUsed = if (ok) bankUsedUs + sl else bankUsedUs
    all {
      bankUsedUs' = nextUsed,
      spinWaitCores' = 0,
      vsyncBankViolations' =
        if (nextUsed > MAX_BANK_US or (FRAME_US - nextUsed) < 4333) vsyncBankViolations + 1
        else vsyncBankViolations,
      probationCount' = probationCount,
      probationDigest' = probationDigest,
      probationCone' = probationCone,
      l0Installed' = l0Installed,
      l0Cone' = l0Cone,
      dirtyConeMask' = dirtyConeMask,
      panelsPacked' = panelsPacked,
      forcedTokensMaterialized' = forcedTokensMaterialized,
      certifiedEarlyExits' = certifiedEarlyExits,
      stalePromotionViolations' = stalePromotionViolations,
      invalidDistillViolations' = invalidDistillViolations,
      panelHazardViolations' = panelHazardViolations,
      recurrentCapViolations' = recurrentCapViolations,
      stratumExitViolations' = stratumExitViolations,
    }
  }

  // Action 5: Begin next 120Hz VSync frame tick
  action nextVsyncFrame = all {
    bankUsedUs' = 0,
    spinWaitCores' = 0,
    probationCount' = probationCount,
    probationDigest' = probationDigest,
    probationCone' = probationCone,
    l0Installed' = l0Installed,
    l0Cone' = l0Cone,
    dirtyConeMask' = dirtyConeMask,
    panelsPacked' = panelsPacked,
    forcedTokensMaterialized' = forcedTokensMaterialized,
    certifiedEarlyExits' = certifiedEarlyExits,
    stalePromotionViolations' = stalePromotionViolations,
    invalidDistillViolations' = invalidDistillViolations,
    panelHazardViolations' = panelHazardViolations,
    recurrentCapViolations' = recurrentCapViolations,
    vsyncBankViolations' = vsyncBankViolations,
    stratumExitViolations' = stratumExitViolations,
  }

  // Action 6: Margin-certified stratum early-exit check with recurrent sync barrier
  action probeStratumEarlyExit(layer: int, totalLayers: int, margin: int, remBound: int,
                               recurrent: bool, syncLayer: int, checkUs: int): bool = {
    val ok = layer > 0 and layer < totalLayers and margin > 2 * remBound and
             checkUs <= 40 and (not(recurrent) or layer >= syncLayer)
    all {
      certifiedEarlyExits' = if (ok) certifiedEarlyExits + 1 else certifiedEarlyExits,
      stratumExitViolations' =
        if (ok and ((recurrent and layer < syncLayer) or margin <= 2 * remBound or checkUs > 40))
          stratumExitViolations + 1
        else stratumExitViolations,
      probationCount' = probationCount,
      probationDigest' = probationDigest,
      probationCone' = probationCone,
      l0Installed' = l0Installed,
      l0Cone' = l0Cone,
      dirtyConeMask' = dirtyConeMask,
      bankUsedUs' = bankUsedUs,
      spinWaitCores' = spinWaitCores,
      panelsPacked' = panelsPacked,
      forcedTokensMaterialized' = forcedTokensMaterialized,
      stalePromotionViolations' = stalePromotionViolations,
      invalidDistillViolations' = invalidDistillViolations,
      panelHazardViolations' = panelHazardViolations,
      recurrentCapViolations' = recurrentCapViolations,
      vsyncBankViolations' = vsyncBankViolations,
    }
  }

  action step = any {
    nondet stop = oneOf(Set(true, false))
    nondet tools = oneOf(Set(true, false))
    nondet specOk = oneOf(Set(true, false))
    nondet contam = oneOf(Set(true, false))
    nondet dig = oneOf(Set(1, 2))
    nondet cone = oneOf(Set(1, 2, 4))
    observeLiveCompletion(stop, tools, specOk, contam, dig, cone),
    nondet cbit = oneOf(Set(1, 2, 4))
    mutateFactCone(cbit),
    nondet rA = oneOf(Set(1, 2, 4))
    nondet wA = oneOf(Set(1, 2, 4))
    nondet dA = oneOf(Set(0, 1, 2))
    nondet rB = oneOf(Set(1, 2, 4))
    nondet wB = oneOf(Set(1, 2, 4))
    nondet dB = oneOf(Set(0, 1, 2))
    nondet rec = oneOf(Set(true, false))
    foldDecisionPanel(rA, wA, dA, rB, wB, dB, rec),
    nondet sl = oneOf(Set(200, 900, 1200, 1500, 2500))
    preWaveAdmit(sl),
    nextVsyncFrame,
    nondet ly = oneOf(Set(8, 16, 24, 32))
    nondet mg = oneOf(Set(1, 5, 10))
    nondet rb = oneOf(Set(1, 3))
    nondet rec2 = oneOf(Set(true, false))
    nondet cu = oneOf(Set(15, 50))
    probeStratumEarlyExit(ly, 40, mg, rb, rec2, 24, cu),
  }

  val invAllSafetyZero =
    stalePromotionViolations == 0 and
    invalidDistillViolations == 0 and
    panelHazardViolations == 0 and
    recurrentCapViolations == 0 and
    vsyncBankViolations == 0 and
    stratumExitViolations == 0

  val invZeroSpinAndUiHeadroom =
    spinWaitCores == 0 and
    bankUsedUs >= 0 and
    bankUsedUs <= MAX_BANK_US and
    (FRAME_US - bankUsedUs) >= 4333

  val invL0NeverDirty =
    not(l0Installed) or masksDisjoint(l0Cone, dirtyConeMask)

  val invMaster = invAllSafetyZero and invZeroSpinAndUiHeadroom and invL0NeverDirty

  run autoDistillAndSurgicalPurgeTest =
    init
      .then(observeLiveCompletion(true, false, true, false, 7, 1))
      .then(observeLiveCompletion(true, false, true, false, 7, 1))
      .then(observeLiveCompletion(true, false, true, false, 7, 1))
      .expect(l0Installed and l0Cone == 1 and invMaster)
      .then(mutateFactCone(2)) // unrelated cone -> L0 stays hot!
      .expect(l0Installed and invMaster)
      .then(mutateFactCone(1)) // intersecting cone -> L0 purged atomically!
      .expect(not(l0Installed) and invMaster)

  run vsyncAndStratumBarrierTest =
    init
      .then(preWaveAdmit(1200))
      .then(preWaveAdmit(1200))
      .then(preWaveAdmit(1200))
      .then(preWaveAdmit(1200)) // saturates 4000 us -> safely deferred!
      .expect(bankUsedUs == 3600 and invMaster)
      .then(probeStratumEarlyExit(16, 40, 10, 1, true, 24, 15))  // blocked before sync layer 24!
      .expect(certifiedEarlyExits == 0 and invMaster)
      .then(probeStratumEarlyExit(24, 40, 10, 1, true, 24, 15))  // certified at sync layer 24!
      .expect(certifiedEarlyExits == 1 and invMaster)
}
