// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine for `Std.Decoding` Declarative Macro Syntax & Rule Algebra:
//   - Dual-layer contract isolation (`tunable` clamped in `[lo, hi]`, `sealed` immutable & hidden)
//   - Compile-time purity firewall rejection
//   - Multi-evaluator bit-exact equivalence (`DirectFast` == `ExplainTrace`)
//   - Single-authority gate charging (0 double-authority cooldown deduction)
//   - Multi-drafter declarative arbitration (hard-escape dominance + paid-prefetch preservation)

module std_decoding_rule_algebra_and_dual_contract_spec {
  pure val TUNABLE_LO: int = 1600
  pure val TUNABLE_HI: int = 2400
  pure val SEALED_CAP: int = 1950

  var tunableVal: int
  var sealedVal: int
  var exportedHasSealed: bool
  var firewallRejected: bool
  var fastAdmit: bool
  var explainAdmit: bool
  var explainReason: int
  var doubleCharged: bool
  var arbSource: int     // 0=none, 1=softGram, 2=ast, 3=dflash
  var arbWidth: int
  var arbCap: int
  var lastHardEsc: bool
  var lastPfPreserved: bool

  pure def clampInt(v: int, lo: int, hi: int): int =
    if (v < lo) lo else if (v > hi) hi else v

  action init = all {
    tunableVal' = 2100,
    sealedVal' = SEALED_CAP,
    exportedHasSealed' = false,
    firewallRejected' = false,
    fastAdmit' = true,
    explainAdmit' = true,
    explainReason' = 0,
    doubleCharged' = false,
    arbSource' = 0,
    arbWidth' = 1,
    arbCap' = 16,
    lastHardEsc' = false,
    lastPfPreserved' = true,
  }

  // Action 1: Dynamic config attempts to override tunable (including wild out-of-bounds values)
  // and attempts to inject a sealed parameter override (must be ignored!).
  action applyDynamicConfigOverride = {
    nondet rawTunable = oneOf(Set(-500, 0, 1599, 1600, 1950, 2100, 2400, 2401, 9999))
    nondet attemptSealed = oneOf(Set(0, 500, 3000))
    all {
      tunableVal' = clampInt(rawTunable, TUNABLE_LO, TUNABLE_HI),
      sealedVal' = sealedVal, // sealed ignores attemptSealed
      exportedHasSealed' = false,
      firewallRejected' = firewallRejected,
      fastAdmit' = fastAdmit,
      explainAdmit' = explainAdmit,
      explainReason' = explainReason,
      doubleCharged' = doubleCharged,
      arbSource' = arbSource,
      arbWidth' = arbWidth,
      arbCap' = arbCap,
      lastHardEsc' = lastHardEsc,
      lastPfPreserved' = lastPfPreserved,
    }
  }

  // Action 2: Evaluate gate-chain under BOTH DirectFastEvaluator and ExplainTraceEvaluator
  action evaluateGateChain = {
    nondet force = oneOf(Set(true, false))
    nondet roiOk = oneOf(Set(true, false))
    nondet vetoCd = oneOf(Set(0, 1, 2))
    nondet innerCd = oneOf(Set(0, 1, 3))
    nondet liveH = oneOf(Set(400, 1200, 1950, 2300, 3500))
    nondet inram = oneOf(Set(true, false))
    nondet verified = oneOf(Set(true, false))
    val effCap = if (tunableVal < sealedVal) tunableVal else sealedVal
    val resFast =
      if (force) true
      else if (not(roiOk)) false
      else if (vetoCd > 0) false
      else if (innerCd > 0) false
      else liveH <= effCap
    val resExplAdmit =
      if (force) true
      else if (not(roiOk)) false
      else if (vetoCd > 0) false
      else if (innerCd > 0) false
      else liveH <= effCap
    val resExplReason =
      if (force) 1
      else if (not(roiOk)) 2
      else if (vetoCd > 0) 3
      else if (innerCd > 0) 4
      else if (liveH <= effCap) 5
      else 6
    val chargeInner = not(verified) and inram
    val chargeOuter = verified or not(inram)
    all {
      fastAdmit' = resFast,
      explainAdmit' = resExplAdmit,
      explainReason' = resExplReason,
      doubleCharged' = (chargeInner and chargeOuter),
      tunableVal' = tunableVal,
      sealedVal' = sealedVal,
      exportedHasSealed' = exportedHasSealed,
      firewallRejected' = firewallRejected,
      arbSource' = arbSource,
      arbWidth' = arbWidth,
      arbCap' = arbCap,
      lastHardEsc' = lastHardEsc,
      lastPfPreserved' = lastPfPreserved,
    }
  }

  // Action 3: Evaluate multi-drafter declarative arbitration
  action evaluateArbiter = {
    nondet hardEsc = oneOf(Set(true, false))
    nondet dfCap = oneOf(Set(4, 8, 16))
    nondet dfOn = oneOf(Set(true, false))
    nondet dfPfHit = oneOf(Set(true, false))
    nondet dfAdm = oneOf(Set(true, false))
    nondet gramLen = oneOf(Set(0, 4, 6, 8, 16))
    nondet astLen = oneOf(Set(0, 3, 6, 10, 16))
    nondet graftN = oneOf(Set(1, 4, 8, 16))
    val gramPre = (gramLen >= 6) and not(dfOn and dfPfHit and (gramLen < dfCap))
    val astPre = (astLen >= 6) and not(dfOn and dfPfHit and (astLen < dfCap))
    val src =
      if (hardEsc) 0
      else if (gramPre) 1
      else if (astPre) 2
      else if (dfOn and dfAdm) 3
      else 0
    val wid =
      if (hardEsc) 1
      else if (gramPre) (if (gramLen < dfCap) gramLen else dfCap)
      else if (astPre) (if (astLen < dfCap) astLen else dfCap)
      else if (dfOn and dfAdm) (if (graftN < dfCap) graftN else dfCap)
      else 1
    val pfOk =
      if (not(hardEsc) and dfOn and dfPfHit and dfAdm and (gramLen < dfCap) and (astLen < dfCap))
        (src == 3)
      else true
    all {
      arbSource' = src,
      arbWidth' = wid,
      arbCap' = dfCap,
      lastHardEsc' = hardEsc,
      lastPfPreserved' = pfOk,
      tunableVal' = tunableVal,
      sealedVal' = sealedVal,
      exportedHasSealed' = exportedHasSealed,
      firewallRejected' = firewallRejected,
      fastAdmit' = fastAdmit,
      explainAdmit' = explainAdmit,
      explainReason' = explainReason,
      doubleCharged' = doubleCharged,
    }
  }

  // Action 4: Compile-time purity firewall checks macro body with forbidden symbol
  action checkPurityFirewall = {
    nondet hasForbidden = oneOf(Set(true, false))
    all {
      firewallRejected' = hasForbidden,
      tunableVal' = tunableVal,
      sealedVal' = sealedVal,
      exportedHasSealed' = exportedHasSealed,
      fastAdmit' = fastAdmit,
      explainAdmit' = explainAdmit,
      explainReason' = explainReason,
      doubleCharged' = doubleCharged,
      arbSource' = arbSource,
      arbWidth' = arbWidth,
      arbCap' = arbCap,
      lastHardEsc' = lastHardEsc,
      lastPfPreserved' = lastPfPreserved,
    }
  }

  action step = any {
    applyDynamicConfigOverride,
    evaluateGateChain,
    evaluateArbiter,
    checkPurityFirewall,
  }

  val invDualLayerContract =
    (tunableVal >= TUNABLE_LO) and
    (tunableVal <= TUNABLE_HI) and
    (sealedVal == SEALED_CAP) and
    not(exportedHasSealed)

  val invEvaluatorParity =
    fastAdmit == explainAdmit

  val invSingleAuthority =
    not(doubleCharged)

  val invArbitrationSound =
    (arbWidth >= 1) and
    (arbWidth <= arbCap) and
    (not(lastHardEsc) or ((arbSource == 0) and (arbWidth == 1))) and
    lastPfPreserved

  val invAll =
    invDualLayerContract and
    invEvaluatorParity and
    invSingleAuthority and
    invArbitrationSound
}
