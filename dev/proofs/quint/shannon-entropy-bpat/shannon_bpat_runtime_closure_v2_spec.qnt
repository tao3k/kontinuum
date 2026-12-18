// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Runtime Closure v2 Quint Spec & 4 Adversarial Negative Mutants (`SB-24..SB-27`).
// Bound 1-to-1 with:
//   - `dev/proofs/lean/ShannonEntropyBpat/ShannonBpatDecodeOptimality.lean` (`SB-24..SB-27`)
//   - `runtime/epistemic-collapse/features/jacobi-lookahead/shannon-bpat-optimality-policy.ss`
//   - `dev/proofs/attacks/shannon-bpat-decode-optimality-attack.json` (`RED-NEG-SB-19..22`)

module shannon_bpat_runtime_closure_v2_spec {

  pure val MAX_OUTER_COOLDOWN = 12
  pure val CODE_MAX_H_MBITS   = 250
  pure val CODE_MIN_MARGIN    = 2500
  pure val CODE_MIN_DWELL     = 2

  var softcapPos: bool
  var softcapApplyCount: int
  var dflashInnerCooldown: int
  var dflashOuterCooldown: int
  var streakResetOnSleep: bool
  var turnCooldownReset: bool
  var prewarmVerifyCovered: bool
  var unifiedCertArmed: bool
  var tapePromoWipes: int
  var inCodeFence: bool
  var codeSensorFresh: bool
  var codeHmbits: int
  var codeMarginMilli: int
  var codeCalmDwell: int
  var codeFenceSpanRank: int

  action init = all {
    softcapPos' = true,
    softcapApplyCount' = 1,
    dflashInnerCooldown' = 0,
    dflashOuterCooldown' = 0,
    streakResetOnSleep' = true,
    turnCooldownReset' = true,
    prewarmVerifyCovered' = true,
    unifiedCertArmed' = true,
    tapePromoWipes' = 0,
    inCodeFence' = false,
    codeSensorFresh' = true,
    codeHmbits' = 0,
    codeMarginMilli' = 12660,
    codeCalmDwell' = 0,
    codeFenceSpanRank' = 2,
  }

  // SB-24: Softcap evaluation (single apply when softcapPos, zero when no softcap)
  action evalSoftcap = {
    nondet sc = oneOf(Set(false, true))
    all {
      softcapPos' = sc,
      softcapApplyCount' = if (sc) 1 else 0,
      dflashInnerCooldown' = dflashInnerCooldown,
      dflashOuterCooldown' = dflashOuterCooldown,
      streakResetOnSleep' = streakResetOnSleep,
      turnCooldownReset' = turnCooldownReset,
      prewarmVerifyCovered' = prewarmVerifyCovered,
      unifiedCertArmed' = unifiedCertArmed,
      tapePromoWipes' = tapePromoWipes,
      inCodeFence' = inCodeFence,
      codeSensorFresh' = codeSensorFresh,
      codeHmbits' = codeHmbits,
      codeMarginMilli' = codeMarginMilli,
      codeCalmDwell' = codeCalmDwell,
      codeFenceSpanRank' = codeFenceSpanRank,
    }
  }

  // SB-25: Single-owner inner DFlash cooldown (<= 8, outer = 0) with streak reset & turn reset
  action stepDflashCooldown = {
    nondet newTurn = oneOf(Set(false, true))
    nondet blocked3 = oneOf(Set(false, true))
    val nextInner =
      if (newTurn) 0
      else if (dflashInnerCooldown > 0) dflashInnerCooldown - 1
      else if (blocked3) 8
      else 0
    all {
      softcapPos' = softcapPos,
      softcapApplyCount' = softcapApplyCount,
      dflashInnerCooldown' = nextInner,
      dflashOuterCooldown' = 0,
      streakResetOnSleep' = true,
      turnCooldownReset' = true,
      prewarmVerifyCovered' = prewarmVerifyCovered,
      unifiedCertArmed' = unifiedCertArmed,
      tapePromoWipes' = tapePromoWipes,
      inCodeFence' = inCodeFence,
      codeSensorFresh' = codeSensorFresh,
      codeHmbits' = codeHmbits,
      codeMarginMilli' = codeMarginMilli,
      codeCalmDwell' = codeCalmDwell,
      codeFenceSpanRank' = codeFenceSpanRank,
    }
  }

  // SB-27: Delayed-sensor code-fence exactness conservation (strictly ZeroUlpExact = 2 inside code fence!)
  action stepCodeFenceCert = {
    nondet inCode = oneOf(Set(false, true))
    nondet fresh  = oneOf(Set(false, true))
    nondet h      = oneOf(Set(0, 120, 500, 1200))
    nondet mrg    = oneOf(Set(400, 1800, 2600, 12660))
    val effRk = if (inCode) 2 else (if (fresh and h <= 250 and mrg >= 2500) 0 else 1)
    all {
      softcapPos' = softcapPos,
      softcapApplyCount' = softcapApplyCount,
      dflashInnerCooldown' = dflashInnerCooldown,
      dflashOuterCooldown' = dflashOuterCooldown,
      streakResetOnSleep' = streakResetOnSleep,
      turnCooldownReset' = turnCooldownReset,
      prewarmVerifyCovered' = prewarmVerifyCovered,
      unifiedCertArmed' = unifiedCertArmed,
      tapePromoWipes' = 0,
      inCodeFence' = inCode,
      codeSensorFresh' = fresh,
      codeHmbits' = h,
      codeMarginMilli' = mrg,
      codeCalmDwell' = 0,
      codeFenceSpanRank' = effRk,
    }
  }

  action step = any { evalSoftcap, stepDflashCooldown, stepCodeFenceCert }

  // Safety Invariants (`SB-24..SB-27`)
  val invSoftcapSingleApply =
    not(softcapPos) or (softcapApplyCount == 1)

  val invSingleOwnerCooldown =
    ((dflashInnerCooldown == 0) or (dflashOuterCooldown == 0)) and
    (dflashInnerCooldown >= 0) and (dflashOuterCooldown >= 0) and
    ((dflashInnerCooldown + dflashOuterCooldown) <= MAX_OUTER_COOLDOWN) and
    streakResetOnSleep and turnCooldownReset

  val invPrewarmVerifyZeroWipe =
    prewarmVerifyCovered and unifiedCertArmed and (tapePromoWipes == 0)

  val invCodeFenceMarginCert =
    not(inCodeFence) or (codeFenceSpanRank >= 2)

  val invAll =
    invSoftcapSingleApply and invSingleOwnerCooldown and
    invPrewarmVerifyZeroWipe and invCodeFenceMarginCert

  // ==================== 4 ADVERSARIAL NEGATIVE MUTANTS (M19..M22) ====================

  // M19 (`RED-NEG-SB-19`): Double-applying softcap in mg_dflash_block_topk_entropy_b collapses p0 = 1/Z
  action m19_doubleSoftcapCollapse = all {
    softcapPos' = true, softcapApplyCount' = 2,
    dflashInnerCooldown' = dflashInnerCooldown, dflashOuterCooldown' = dflashOuterCooldown,
    streakResetOnSleep' = streakResetOnSleep, turnCooldownReset' = turnCooldownReset,
    prewarmVerifyCovered' = prewarmVerifyCovered, unifiedCertArmed' = unifiedCertArmed,
    tapePromoWipes' = tapePromoWipes, inCodeFence' = inCodeFence,
    codeSensorFresh' = codeSensorFresh, codeHmbits' = codeHmbits,
    codeMarginMilli' = codeMarginMilli, codeCalmDwell' = codeCalmDwell,
    codeFenceSpanRank' = codeFenceSpanRank,
  }
  action stepM19 = any { step, m19_doubleSoftcapCollapse }

  // M20 (`RED-NEG-SB-20`): Stacked inner(8) + outer(12) cooldown creates 116-wave DFlash deadlock
  action m20_stackedCooldownDeadlock = all {
    dflashInnerCooldown' = 8, dflashOuterCooldown' = 12,
    streakResetOnSleep' = false, turnCooldownReset' = true,
    softcapPos' = softcapPos, softcapApplyCount' = softcapApplyCount,
    prewarmVerifyCovered' = prewarmVerifyCovered, unifiedCertArmed' = unifiedCertArmed,
    tapePromoWipes' = tapePromoWipes, inCodeFence' = inCodeFence,
    codeSensorFresh' = codeSensorFresh, codeHmbits' = codeHmbits,
    codeMarginMilli' = codeMarginMilli, codeCalmDwell' = codeCalmDwell,
    codeFenceSpanRank' = codeFenceSpanRank,
  }
  action stepM20 = any { step, m20_stackedCooldownDeadlock }

  // M21 (`RED-NEG-SB-21`): Prewarm skips verify widths or leaves unifiedCertArmed=false causing Turn-1 global wipe
  action m21_prewarmVerifyGapOrWipe = all {
    prewarmVerifyCovered' = false, unifiedCertArmed' = false, tapePromoWipes' = 1,
    softcapPos' = softcapPos, softcapApplyCount' = softcapApplyCount,
    dflashInnerCooldown' = dflashInnerCooldown, dflashOuterCooldown' = dflashOuterCooldown,
    streakResetOnSleep' = streakResetOnSleep, turnCooldownReset' = turnCooldownReset,
    inCodeFence' = inCodeFence, codeSensorFresh' = codeSensorFresh,
    codeHmbits' = codeHmbits, codeMarginMilli' = codeMarginMilli,
    codeCalmDwell' = codeCalmDwell, codeFenceSpanRank' = codeFenceSpanRank,
  }
  action stepM21 = any { step, m21_prewarmVerifyGapOrWipe }

  // M22 (`RED-NEG-SB-22`): Relaxing code fence under 1-wave delayed sensor flips boundary tokens & breaks Trace-JIT parity
  action m22_unverifiedCodeFenceRelax = all {
    inCodeFence' = true, codeSensorFresh' = true, codeHmbits' = 0,
    codeMarginMilli' = 12660, codeCalmDwell' = 2, codeFenceSpanRank' = 1,
    softcapPos' = softcapPos, softcapApplyCount' = softcapApplyCount,
    dflashInnerCooldown' = dflashInnerCooldown, dflashOuterCooldown' = dflashOuterCooldown,
    streakResetOnSleep' = streakResetOnSleep, turnCooldownReset' = turnCooldownReset,
    prewarmVerifyCovered' = prewarmVerifyCovered, unifiedCertArmed' = unifiedCertArmed,
    tapePromoWipes' = tapePromoWipes,
  }
  action stepM22 = any { step, m22_unverifiedCodeFenceRelax }
}
