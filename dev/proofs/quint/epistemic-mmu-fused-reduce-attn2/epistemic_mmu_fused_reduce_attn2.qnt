/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Quint State Machine for REQ-EMMU-56..57:
 *   - Zero-Barrier Fused Stage-5 Reduce + Layer-(l+1) Stage-1 RMSNorm pipeline
 *   - M64 x N32 x K64 Half-Core FP16-Input Router
 *   - ATTN-2 Intensional Zero-Mask Predicate (DFS interval + 2-bit Dusa exclusion)
 *   - Live OS VM Pressure Oracle & Residency Admission Circuit Breaker
 */

module epistemic_mmu_fused_reduce_attn2 {
  val MAX_LAYERS : int = 40
  val HALF_CORE_CAP : int = 16384
  val ROUTER_M64_SRAM : int = 13824
  val FUSED_REDUCE_SRAM : int = 160
  val TOTAL_RAM_MIB : int = 32768
  val OS_RESERVE_MIB : int = 10159
  val BUDGET_MIB : int = 22609

  var layerIdx : int
  var curB : int
  var stage1Fused : bool
  var barriersSaved : int
  var routerM64Dispatches : int
  var attn2Checks : int
  var attn2Violations : int
  var availPct : int
  var pressureLevel : int
  var activePrimaries : int
  var activeAux : int
  var wiredMib : int

  pure def pressureFromPct(pct : int) : int =
    if (pct >= 25) 0 else if (pct >= 15) 1 else 2

  pure def attn2Vis(qIn : int, qOut : int, qDusa : int, kIn : int, kOut : int, kDusa : int) : bool =
    qIn <= qOut and kIn <= kOut and
    qDusa >= 0 and qDusa <= 3 and kDusa >= 0 and kDusa <= 3 and
    kIn <= qIn and qOut <= kOut and
    not((qDusa == 1 and kDusa == 1) or (qDusa == 2 and kDusa == 2) or (qDusa == 3 and kDusa > 0) or (kDusa == 3 and qDusa > 0))

  action init = all {
    layerIdx' = 0,
    curB' = 512,
    stage1Fused' = false,
    barriersSaved' = 0,
    routerM64Dispatches' = 0,
    attn2Checks' = 0,
    attn2Violations' = 0,
    availPct' = 45,
    pressureLevel' = 0,
    activePrimaries' = 0,
    activeAux' = 0,
    wiredMib' = 0,
  }

  /* Advance one MoE layer with Fused Reduce+Next-RMSNorm iff curB == nextB and !mutates */
  action stepLayerFused = all {
    layerIdx < MAX_LAYERS,
    nondet nextB = Set(curB, if (curB >= 256) curB / 2 else curB).oneOf()
    nondet nextMutates = Set(false, true).oneOf()
    val canFuse = (layerIdx + 1 < MAX_LAYERS) and (curB == nextB) and (not(nextMutates))
    all {
      layerIdx' = layerIdx + 1,
      curB' = nextB,
      stage1Fused' = canFuse,
      barriersSaved' = if (canFuse) barriersSaved + 1 else barriersSaved,
      routerM64Dispatches' = if (curB > 16) routerM64Dispatches + 1 else routerM64Dispatches,
      attn2Checks' = attn2Checks,
      attn2Violations' = attn2Violations,
      availPct' = availPct,
      pressureLevel' = pressureLevel,
      activePrimaries' = activePrimaries,
      activeAux' = activeAux,
      wiredMib' = wiredMib,
    }
  }

  /* Verify ATTN-2 intensional zero-mask predicate never admits conflicting Dusa branches */
  action stepAttn2Check = {
    nondet qIn = 0.to(10).oneOf()
    nondet qSpan = 0.to(4).oneOf()
    nondet kIn = 0.to(10).oneOf()
    nondet kSpan = 0.to(8).oneOf()
    nondet qD = Set(0, 1, 2).oneOf()
    nondet kD = Set(0, 1, 2).oneOf()
    val vis = attn2Vis(qIn, qIn + qSpan, qD, kIn, kIn + kSpan, kD)
    val bad = vis and (qD != 0 and qD == kD)
    all {
      layerIdx' = layerIdx,
      curB' = curB,
      stage1Fused' = stage1Fused,
      barriersSaved' = barriersSaved,
      routerM64Dispatches' = routerM64Dispatches,
      attn2Checks' = attn2Checks + 1,
      attn2Violations' = if (bad) attn2Violations + 1 else attn2Violations,
      availPct' = availPct,
      pressureLevel' = pressureLevel,
      activePrimaries' = activePrimaries,
      activeAux' = activeAux,
      wiredMib' = wiredMib,
    }
  }

  /* Live OS VM pressure sample + residency admission/release */
  action stepPressureAndAdmit = {
    nondet pct = Set(10, 18, 30, 50).oneOf()
    nondet role = Set(1, 2).oneOf()
    nondet sz = Set(2048, 14000, 19500).oneOf()
    val lvl = pressureFromPct(pct)
    val canAdmit =
      (lvl < 2) and
      (wiredMib + sz <= BUDGET_MIB) and
      ((role == 1 and activePrimaries == 0) or
       (role == 2 and lvl == 0 and activeAux == 0 and sz <= 4096))
    all {
      layerIdx' = layerIdx,
      curB' = curB,
      stage1Fused' = stage1Fused,
      barriersSaved' = barriersSaved,
      routerM64Dispatches' = routerM64Dispatches,
      attn2Checks' = attn2Checks,
      attn2Violations' = attn2Violations,
      availPct' = pct,
      pressureLevel' = lvl,
      activePrimaries' = if (canAdmit and role == 1) activePrimaries + 1 else activePrimaries,
      activeAux' = if (canAdmit and role == 2) activeAux + 1 else activeAux,
      wiredMib' = if (canAdmit) wiredMib + sz else wiredMib,
    }
  }

  action stepRelease = all {
    activePrimaries > 0 or activeAux > 0,
    layerIdx' = layerIdx,
    curB' = curB,
    stage1Fused' = stage1Fused,
    barriersSaved' = barriersSaved,
    routerM64Dispatches' = routerM64Dispatches,
    attn2Checks' = attn2Checks,
    attn2Violations' = attn2Violations,
    availPct' = availPct,
    pressureLevel' = pressureLevel,
    activePrimaries' = 0,
    activeAux' = 0,
    wiredMib' = 0,
  }

  action step = any {
    stepLayerFused,
    stepAttn2Check,
    stepPressureAndAdmit,
    stepRelease,
  }

  val invHalfCoreSramSafe : bool =
    ROUTER_M64_SRAM <= HALF_CORE_CAP and FUSED_REDUCE_SRAM <= HALF_CORE_CAP

  val invBarriersBounded : bool =
    barriersSaved <= MAX_LAYERS - 1 and barriersSaved <= layerIdx

  val invZeroAttn2Violations : bool =
    attn2Violations == 0

  val invResidencyAndOsHeadroom : bool =
    activePrimaries <= 1 and
    activeAux <= 1 and
    wiredMib <= BUDGET_MIB and
    (TOTAL_RAM_MIB - wiredMib >= OS_RESERVE_MIB)

  val invAll : bool =
    invHalfCoreSramSafe and
    invBarriersBounded and
    invZeroAttn2Violations and
    invResidencyAndOsHeadroom
}
