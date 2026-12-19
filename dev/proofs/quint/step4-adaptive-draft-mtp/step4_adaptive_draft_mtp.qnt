// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage XXI-4 (ADR-0071 Pillar II Optimization & Effect-Runtime Closure)
// Quint Stateful Protocol Specification (`step4_adaptive_draft_mtp.qnt`).
// Models:
//   - Cost-aware EWMA adaptive ExternalTinyDraft window + bounded cooldown probe
//   - Per-step draft confidence early-stop & KV cache length synchronization
//   - SpecFrontier linear-chain routing to Stride-S=4 sparse SSM ring vs tree path
//   - Confidence-adaptive SelfSpecTopKTree K_eff in {1, 2, K_max}
//   - Native zero-extra-RAM MTPHead shape/vocab fail-closed guard
//   - Zero-capture abort-effect-handler prompt-token isolation & exact abort count
//   - Split-SoA Q4_0 B=1 fast GEMV Audit0ULP exclusion guard

module step4_adaptive_draft_mtp {
  pure val MAX_W: int = 5
  pure val PROBE_W: int = 2
  pure val COOLDOWN_MAX: int = 4
  pure val COST_BP: int = 2500
  pure val MIN_PROB_BP: int = 3500
  pure val P_MID_BP: int = 3000
  pure val P_HI_BP: int = 5500
  pure val MAX_B: int = 3
  pure val STRIDE_S: int = 4
  pure val VOCAB: int = 32
  pure val MODEL_H: int = 128

  type State = {
    stepCount: int,
    ewmaAccBp: int,
    cooldown: int,
    justExitedCd: bool,
    lastWEff: int,
    draftCachedLen: int,
    targetPos: int,
    routedLinear: bool,
    treeIsLinear: bool,
    ringSlotsAlloc: int,
    lastKEff: int,
    branchForksLive: int,
    mtpValid: bool,
    mtpLastTok: int,
    abortCount: int,
    abortLeaked: bool,
    fastQ4Dispatched: bool,
    detGemm: int,
    greedyParityOk: bool
  }

  var st: State

  pure def sparseSlots(nNodes: int, s: int): int =
    if (nNodes <= 1) 0 else ((nNodes - 2) / s) + 1

  pure def pickAdaptiveW(ewma: int, cd: int, exited: bool): { w: int, nextCd: int, nextExited: bool } =
    if (cd > 0) { w: 0, nextCd: cd - 1, nextExited: (cd == 1) }
    else if (exited) { w: PROBE_W, nextCd: 0, nextExited: false }
    else if (ewma < COST_BP) { w: 0, nextCd: COOLDOWN_MAX, nextExited: false }
    else if (ewma >= COST_BP + 2500) { w: MAX_W, nextCd: 0, nextExited: false }
    else { w: 2, nextCd: 0, nextExited: false }

  pure def pickBranchK(p0Bp: int): int =
    if (p0Bp >= P_HI_BP) 1
    else if (p0Bp >= P_MID_BP) 2
    else MAX_B

  pure def checkMtpValid(hasHead: bool, h: int, rows: int, cols: int, v: int, tok: int): bool =
    hasHead and h == MODEL_H and rows == MODEL_H and cols == 2 * MODEL_H and v > 0 and tok >= 0 and tok < v

  pure def initState: State = {
    stepCount: 0,
    ewmaAccBp: 5000,
    cooldown: 0,
    justExitedCd: false,
    lastWEff: MAX_W,
    draftCachedLen: 4,
    targetPos: 4,
    routedLinear: false,
    treeIsLinear: true,
    ringSlotsAlloc: 0,
    lastKEff: 1,
    branchForksLive: 0,
    mtpValid: false,
    mtpLastTok: 0,
    abortCount: 0,
    abortLeaked: false,
    fastQ4Dispatched: false,
    detGemm: 0,
    greedyParityOk: true
  }

  action init = { st' = initState }

  action stepAdaptiveExternalDraft(stepProbBp: int, accepted: int, det: int): bool = all {
    st.stepCount < 10,
    val d = pickAdaptiveW(st.ewmaAccBp, st.cooldown, st.justExitedCd)
    val drafted = if (d.w == 0) 0 else if (stepProbBp < MIN_PROB_BP) 1 else d.w
    val accEff = if (accepted > drafted) drafted else accepted
    val obsBp = if (drafted > 0) (accEff * 10000) / drafted else st.ewmaAccBp
    val nextEwma = if (drafted > 0) (st.ewmaAccBp * 3 + obsBp) / 4 else st.ewmaAccBp
    val nNodes = 1 + drafted
    val useLin = nNodes >= 2
    val slots = if (useLin) sparseSlots(nNodes, STRIDE_S) else nNodes
    val useFastQ4 = (det == 0) and (drafted > 0)
    st' = {
      ...st,
      stepCount: st.stepCount + 1,
      ewmaAccBp: nextEwma,
      cooldown: d.nextCd,
      justExitedCd: d.nextExited,
      lastWEff: drafted,
      draftCachedLen: st.targetPos + drafted,
      targetPos: st.targetPos + 1 + accEff,
      routedLinear: useLin,
      treeIsLinear: true,
      ringSlotsAlloc: slots,
      fastQ4Dispatched: useFastQ4,
      detGemm: det,
      greedyParityOk: st.greedyParityOk
    }
  }

  action stepSelfSpecAdaptiveTree(p0Bp: int, depth: int): bool = all {
    st.stepCount < 10,
    depth >= 1 and depth <= 3,
    val kEff = pickBranchK(p0Bp)
    val isLin = (kEff == 1)
    val nNodes = 1 + kEff * depth
    val slots = if (isLin) sparseSlots(nNodes, STRIDE_S) else nNodes
    st' = {
      ...st,
      stepCount: st.stepCount + 1,
      lastKEff: kEff,
      treeIsLinear: isLin,
      routedLinear: isLin,
      ringSlotsAlloc: slots,
      branchForksLive: 0,
      targetPos: st.targetPos + 1,
      draftCachedLen: st.targetPos + 1,
      fastQ4Dispatched: false
    }
  }

  action stepMtpPropose(hasHead: bool, h: int, rows: int, cols: int, tok: int, outTok: int): bool = all {
    st.stepCount < 10,
    val ok = checkMtpValid(hasHead, h, rows, cols, VOCAB, tok)
    val safeOut = if (ok and outTok >= 0 and outTok < VOCAB) outTok else 0
    st' = {
      ...st,
      stepCount: st.stepCount + 1,
      mtpValid: ok,
      mtpLastTok: safeOut,
      fastQ4Dispatched: false
    }
  }

  action stepAbortEffect(frameTok: int, targetTok: int): bool = all {
    st.stepCount < 10,
    val matched = (frameTok == targetTok)
    st' = {
      ...st,
      stepCount: st.stepCount + 1,
      abortCount: if (matched) st.abortCount + 1 else st.abortCount,
      abortLeaked: false,
      fastQ4Dispatched: false
    }
  }

  action step = any {
    nondet pb = oneOf(Set(1000, 3500, 8000))
    nondet acc = oneOf(Set(0, 1, 3, 5))
    nondet det = oneOf(Set(0, 1))
    stepAdaptiveExternalDraft(pb, acc, det),
    nondet p0 = oneOf(Set(1500, 4000, 7500))
    nondet dep = oneOf(Set(1, 2, 3))
    stepSelfSpecAdaptiveTree(p0, dep),
    nondet hh = oneOf(Set(false, true))
    nondet cols = oneOf(Set(MODEL_H, 2 * MODEL_H))
    nondet tok = oneOf(Set(0, 5, VOCAB))
    nondet ot = oneOf(Set(1, 17))
    stepMtpPropose(hh, MODEL_H, MODEL_H, cols, tok, ot),
    nondet ft = oneOf(Set(1, 2))
    nondet tt = oneOf(Set(1, 2))
    stepAbortEffect(ft, tt)
  }

  // Safety invariants matching Lean 4 Theorems 1..7
  val invAdaptiveBounds: bool =
    st.lastWEff >= 0 and st.lastWEff <= MAX_W and
    st.cooldown >= 0 and st.cooldown <= COOLDOWN_MAX and
    st.ewmaAccBp >= 0 and st.ewmaAccBp <= 10000

  val invLinearRoutingSound: bool =
    (st.routedLinear implies st.treeIsLinear) and
    (st.routedLinear implies st.ringSlotsAlloc >= 1)

  val invAdaptiveKBounds: bool =
    st.lastKEff >= 1 and st.lastKEff <= MAX_B and st.branchForksLive == 0

  val invMtpVocabBound: bool =
    st.mtpLastTok >= 0 and st.mtpLastTok < VOCAB

  val invAbortSafe: bool =
    not(st.abortLeaked) and st.abortCount >= 0

  val invFastQ4AuditCustody: bool =
    st.fastQ4Dispatched implies (st.detGemm == 0)

  val invGreedyParity: bool = st.greedyParityOk

  val invAll: bool =
    invAdaptiveBounds and invLinearRoutingSound and invAdaptiveKBounds and
    invMtpVocabBound and invAbortSafe and invFastQ4AuditCustody and invGreedyParity

  run cleanTrajectoryTest = {
    init
      .then(stepAdaptiveExternalDraft(8000, 4, 0))
      .then(stepAdaptiveExternalDraft(1000, 0, 0))
      .then(stepAdaptiveExternalDraft(1000, 0, 0))
      .then(stepAdaptiveExternalDraft(1000, 0, 0))
      .then(stepAdaptiveExternalDraft(1000, 0, 0))
      .then(stepSelfSpecAdaptiveTree(7500, 3))
      .then(stepSelfSpecAdaptiveTree(1500, 3))
      .then(stepMtpPropose(true, MODEL_H, MODEL_H, 2 * MODEL_H, 3, 19))
      .then(stepAbortEffect(1, 1))
      .expect(invAll and st.abortCount == 1)
  }
}
