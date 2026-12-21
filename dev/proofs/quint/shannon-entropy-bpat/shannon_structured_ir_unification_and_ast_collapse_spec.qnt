// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Model checking specification for SG-1..SG-3:
//   - SG-1: Structural collapse certificate parity (`BoundedKl` on in-RAM DFlash,
//           exact floor preservation, recurrent floor >= 1) + `B <= 32` single-pass
//           fused forced-prefix shortlist + Syntactic Roofline escape.
//   - SG-2: Fail-closed single-authority Typed Structured IR admission (`json-schema`,
//           `regex`, `deflanguage` packs, `antlr4`) + warm open-span continuity.
//   - SG-3: Zero-GPU streaming code-AST auxiliary drafting (`0-ULP` target verified,
//           strictly bounded <= dfCap, zero prose interference).

module shannon_structured_ir_unification_and_ast_collapse_spec {
  pure def max2(a: int, b: int): int = if (a >= b) a else b
  pure def min2(a: int, b: int): int = if (a <= b) a else b

  // SG-1: Structural decode certificate rank (`0=BoundedKl, 1=Argmax, 2=ZeroUlpExact`).
  pure def eccStructuralDecodeCertRank(
      hasPdrv: bool, inramStrided: bool, dfActive: bool, coalReady: bool,
      isRecurrent: bool, callerFloorRank: int, prewiredMinRank: int): int = {
    val baseRank = if (hasPdrv) max2(callerFloorRank, prewiredMinRank) else callerFloorRank
    val asymRank =
      if (inramStrided and dfActive and coalReady and callerFloorRank == 0) 0 else baseRank
    val recFloor = if (isRecurrent) 1 else 0
    max2(recFloor, asymRank)
  }

  pure def eccFusedForcedPrefixCap(rawPend: int, hwMaxBatch: int): int =
    min2(rawPend, min2(hwMaxBatch, 16))

  pure def forcedPrefixGpuPasses(rawPend: int, cap: int): int =
    if (rawPend <= 0 or cap <= 0) 0
    else if (rawPend <= cap) 1
    else 2

  // SG-2: Single-authority Typed Structured IR fail-closed admission.
  pure def structuredIrAdmissible(
      isJsonSchema: bool, isRegex: bool, isBuiltinPack: bool, isAntlr4: bool,
      validNormalized: bool): bool =
    (isJsonSchema or isRegex or isBuiltinPack or isAntlr4) and validNormalized

  // SG-3: Zero-GPU streaming code-AST auxiliary draft admission & bounded graft.
  pure def streamingAstAdmissible(inCode: bool, candLen: int, dfCap: int): bool =
    inCode and candLen >= 2 and dfCap >= 2

  pure def streamingAstGraftedTotal(dfNodes: int, astCandLen: int, dfCap: int): int =
    min2(dfCap, dfNodes + (if (astCandLen > 0) astCandLen - 1 else 0))

  // State variables
  var activeCertRank: int
  var callerFloor: int
  var isRecurrentModel: bool
  var lastRawPend: int
  var lastGpuPasses: int
  var lastIrAccepted: bool
  var lastIrValid: bool
  var lastInCode: bool
  var lastAstGrafted: bool
  var lastVerifyNodes: int
  var lastDfCap: int
  var openFieldIdx: int
  var warmContinueUsed: bool

  action init = all {
    activeCertRank' = 0,
    callerFloor' = 0,
    isRecurrentModel' = false,
    lastRawPend' = 0,
    lastGpuPasses' = 0,
    lastIrAccepted' = false,
    lastIrValid' = true,
    lastInCode' = false,
    lastAstGrafted' = false,
    lastVerifyNodes' = 1,
    lastDfCap' = 8,
    openFieldIdx' = 0,
    warmContinueUsed' = false,
  }

  action stepStructuralCertSync = {
    nondet hasPdrv = oneOf(Set(true, false))
    nondet inram = oneOf(Set(true, false))
    nondet dfAct = oneOf(Set(true, false))
    nondet coal = oneOf(Set(true, false))
    nondet rec = oneOf(Set(true, false))
    nondet cFloor = oneOf(Set(0, 1, 2))
    nondet pMin = oneOf(Set(0, 1, 2))
    val rk = eccStructuralDecodeCertRank(hasPdrv, inram, dfAct, coal, rec, cFloor, pMin)
    all {
      activeCertRank' = rk,
      callerFloor' = cFloor,
      isRecurrentModel' = rec,
      lastRawPend' = lastRawPend,
      lastGpuPasses' = lastGpuPasses,
      lastIrAccepted' = lastIrAccepted,
      lastIrValid' = lastIrValid,
      lastInCode' = lastInCode,
      lastAstGrafted' = lastAstGrafted,
      lastVerifyNodes' = lastVerifyNodes,
      lastDfCap' = lastDfCap,
      openFieldIdx' = openFieldIdx,
      warmContinueUsed' = warmContinueUsed,
    }
  }

  action stepFusedForcedPrefix = {
    nondet rawP = oneOf(Set(1, 4, 8, 12, 16))
    nondet hwMax = oneOf(Set(16, 32, 64))
    val cap = eccFusedForcedPrefixCap(rawP, hwMax)
    val passes = forcedPrefixGpuPasses(rawP, cap)
    all {
      activeCertRank' = activeCertRank,
      callerFloor' = callerFloor,
      isRecurrentModel' = isRecurrentModel,
      lastRawPend' = rawP,
      lastGpuPasses' = passes,
      lastIrAccepted' = lastIrAccepted,
      lastIrValid' = lastIrValid,
      lastInCode' = lastInCode,
      lastAstGrafted' = lastAstGrafted,
      lastVerifyNodes' = lastVerifyNodes,
      lastDfCap' = lastDfCap,
      openFieldIdx' = openFieldIdx,
      warmContinueUsed' = warmContinueUsed,
    }
  }

  action stepCompileStructuredIr = {
    nondet j = oneOf(Set(true, false))
    nondet r = oneOf(Set(true, false))
    nondet p = oneOf(Set(true, false))
    nondet a = oneOf(Set(true, false))
    nondet ok = oneOf(Set(true, false))
    all {
      activeCertRank' = activeCertRank,
      callerFloor' = callerFloor,
      isRecurrentModel' = isRecurrentModel,
      lastRawPend' = lastRawPend,
      lastGpuPasses' = lastGpuPasses,
      lastIrAccepted' = structuredIrAdmissible(j, r, p, a, ok),
      lastIrValid' = ok,
      lastInCode' = lastInCode,
      lastAstGrafted' = lastAstGrafted,
      lastVerifyNodes' = lastVerifyNodes,
      lastDfCap' = lastDfCap,
      openFieldIdx' = 0,
      warmContinueUsed' = false,
    }
  }

  action stepOpenSpanField = {
    val nxtIdx = if (openFieldIdx < 6) openFieldIdx + 1 else 0
    all {
      activeCertRank' = activeCertRank,
      callerFloor' = callerFloor,
      isRecurrentModel' = isRecurrentModel,
      lastRawPend' = lastRawPend,
      lastGpuPasses' = lastGpuPasses,
      lastIrAccepted' = lastIrAccepted,
      lastIrValid' = lastIrValid,
      lastInCode' = lastInCode,
      lastAstGrafted' = lastAstGrafted,
      lastVerifyNodes' = lastVerifyNodes,
      lastDfCap' = lastDfCap,
      openFieldIdx' = nxtIdx,
      warmContinueUsed' = (nxtIdx > 0),
    }
  }

  action stepStreamingAstGraft = {
    nondet inCode = oneOf(Set(true, false))
    nondet candLen = oneOf(Set(0, 1, 2, 4, 6))
    nondet dfCap = oneOf(Set(4, 8, 16))
    nondet dfNodes = oneOf(Set(1, 3, 5, 8))
    val admit = streamingAstAdmissible(inCode, candLen, dfCap)
    val total = if (admit) streamingAstGraftedTotal(min2(dfNodes, dfCap), candLen, dfCap)
                else min2(dfNodes, dfCap)
    all {
      activeCertRank' = activeCertRank,
      callerFloor' = callerFloor,
      isRecurrentModel' = isRecurrentModel,
      lastRawPend' = lastRawPend,
      lastGpuPasses' = lastGpuPasses,
      lastIrAccepted' = lastIrAccepted,
      lastIrValid' = lastIrValid,
      lastInCode' = inCode,
      lastAstGrafted' = admit,
      lastVerifyNodes' = total,
      lastDfCap' = dfCap,
      openFieldIdx' = openFieldIdx,
      warmContinueUsed' = warmContinueUsed,
    }
  }

  action step = any {
    stepStructuralCertSync,
    stepFusedForcedPrefix,
    stepCompileStructuredIr,
    stepOpenSpanField,
    stepStreamingAstGraft,
  }

  // Invariants
  val invCertFloorsRespected =
    (activeCertRank >= callerFloor) and
    (not(isRecurrentModel) or activeCertRank >= 1)

  val invFusedPrefixSinglePassUpTo16 =
    (lastRawPend <= 0) or (lastRawPend <= 16 implies lastGpuPasses == 1)

  val invFailClosedStructuredIr =
    lastIrAccepted implies lastIrValid

  val invStreamingAstBoundedAndProseClean =
    (lastAstGrafted implies lastInCode) and
    (lastVerifyNodes <= lastDfCap)

  val invOpenSpanWarmContinuity =
    warmContinueUsed == (openFieldIdx > 0)

  val invAll =
    invCertFloorsRespected and
    invFusedPrefixSinglePassUpTo16 and
    invFailClosedStructuredIr and
    invStreamingAstBoundedAndProseClean and
    invOpenSpanWarmContinuity
}
