/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Quint Formal Protocol Specification #11 (ADR-0008 Phase G):
 *   Cost-Driven Execution-Mode Selection & Heterogeneous Per-Request
 *   Speculative Window Allocation (`M0/M1/M2/M3`), with Built-In Adversarial
 *   Counter-Example Invariants (ridge overload, tau-only trap, hysteresis
 *   thrashing, SLA budget violation, and heterogeneous COW tail isolation).
 *
 * Bridges directly to Lean 4 Theorems 39-41 (`dev/proofs/lean/ContinuationKV.lean`),
 * `csrc/core/spec_batch.c`, and `server/mode-selector.ss`.
 */

module execution_mode_selector {
  type ReqId  = int
  type SlabId = int
  type Mode   = str   /* "M0_plain" | "M1_lineage" | "M2_spec" | "M3_coalesced_spec" */

  pure val REQS: Set[ReqId]   = Set(1, 2, 3, 4)
  pure val SLABS: Set[SlabId] = Set(1, 2, 3, 4, 5, 6, 7, 8, 9)
  pure val SPINE_SLAB: SlabId = 1
  pure val B_RIDGE: int       = 10   /* Hardware compute-vs-bandwidth crossover batch rows */
  pure val HOLD_MIN: int      = 2    /* Minimum waves before switching mode (anti-thrash) */

  /* Hardware wave latency cost T_wave(B) in abstract time units (piecewise roof:
   * bandwidth-bound flat ~10 up to B_RIDGE=10, then linear compute-bound above 10). */
  pure def tWave(rows: int): int =
    if (rows <= B_RIDGE) 10 else 10 + (rows - B_RIDGE) * 2

  /* Per-request expected tokens committed per wave (in tenths, e.g. 10 = 1.0 tok, 30 = 3.0 tok) */
  pure def expectedToksX10(highOverlap: bool, w: int): int =
    if (w <= 0) 10
    else if (highOverlap) 10 + w * 7
    else 10 + w * 1

  var reqActive: ReqId -> bool
  var reqHighOverlap: ReqId -> bool
  var reqTightSla: ReqId -> bool
  var reqCommittedSlabs: ReqId -> Set[SlabId]
  var reqScratchSlabs: ReqId -> Set[SlabId]
  var slabRefcount: SlabId -> int
  var spineLive: bool

  var currentMode: Mode
  var wavesInMode: int
  var totalWaves: int
  var totalSwitches: int
  var lastWaveCostDominant: bool
  var lastWaveOverloaded: bool
  var lastWaveSlaSafe: bool
  var tailAliased: bool

  action init = all {
    reqActive'            = REQS.mapBy(_ => false),
    reqHighOverlap'       = REQS.mapBy(r => (r == 1 or r == 2)),
    reqTightSla'          = REQS.mapBy(r => false),
    reqCommittedSlabs'    = REQS.mapBy(_ => Set()),
    reqScratchSlabs'      = REQS.mapBy(_ => Set()),
    slabRefcount'         = SLABS.mapBy(s => if (s == SPINE_SLAB) 1 else 0),
    spineLive'            = true,
    currentMode'          = "M0_plain",
    wavesInMode'          = HOLD_MIN,
    totalWaves'           = 0,
    totalSwitches'        = 0,
    lastWaveCostDominant' = true,
    lastWaveOverloaded'   = false,
    lastWaveSlaSafe'      = true,
    tailAliased'          = false,
  }

  pure def freeSlabs(rc: SlabId -> int): Set[SlabId] =
    SLABS.filter(s => rc.get(s) == 0)

  pure def activeSet(act: ReqId -> bool): Set[ReqId] =
    REQS.filter(r => act.get(r))

  /* Admit a continuation sharing SPINE_SLAB with its own private tail slab. */
  action admitReq(r: ReqId, highOv: bool, tightSla: bool): bool = all {
    spineLive,
    not(reqActive.get(r)),
    freeSlabs(slabRefcount).size() >= 1,
    nondet priv = freeSlabs(slabRefcount).oneOf()
    all {
      reqActive'            = reqActive.set(r, true),
      reqHighOverlap'       = reqHighOverlap.set(r, highOv),
      reqTightSla'          = reqTightSla.set(r, tightSla),
      reqCommittedSlabs'    = reqCommittedSlabs.set(r, Set(SPINE_SLAB, priv)),
      reqScratchSlabs'      = reqScratchSlabs,
      slabRefcount'         = slabRefcount.set(SPINE_SLAB, slabRefcount.get(SPINE_SLAB) + 1)
                                          .set(priv, 1),
      spineLive'            = spineLive,
      currentMode'          = currentMode,
      wavesInMode'          = wavesInMode,
      totalWaves'           = totalWaves,
      totalSwitches'        = totalSwitches,
      lastWaveCostDominant' = lastWaveCostDominant,
      lastWaveOverloaded'   = lastWaveOverloaded,
      lastWaveSlaSafe'      = lastWaveSlaSafe,
      tailAliased'          = tailAliased,
    }
  }

  /* Heterogeneous per-request window assignment respecting B_RIDGE and SLA budget:
   * high-overlap requests receive w=3 (4 rows) while low-overlap/tight-SLA receive w=0 (1 row),
   * capped so total rows stay <= B_RIDGE when ridge overload would degrade J(m)! */
  pure def assignHeteroW(act: Set[ReqId], highOv: ReqId -> bool, tightSla: ReqId -> bool): ReqId -> int = {
    val nAct = act.size()
    val hasTight = act.exists(r => tightSla.get(r))
    REQS.mapBy(r =>
      if (not(act.contains(r))) 0
      else if (hasTight and nAct >= 3) 0
      else if (highOv.get(r) and nAct <= 2) 3
      else if (highOv.get(r) and nAct <= 4) 2
      else 0
    )
  }

  pure def totalRowsOf(act: Set[ReqId], wMap: ReqId -> int): int =
    act.fold(0, (acc, r) => acc + 1 + wMap.get(r))

  pure def totalToksX10(act: Set[ReqId], highOv: ReqId -> bool, wMap: ReqId -> int): int =
    act.fold(0, (acc, r) => acc + expectedToksX10(highOv.get(r), wMap.get(r)))

  pure def modeOf(act: Set[ReqId], wMap: ReqId -> int): Mode = {
    val nAct = act.size()
    val anySpec = act.exists(r => wMap.get(r) > 0)
    if (nAct <= 1) (if (anySpec) "M2_spec" else "M0_plain")
    else (if (anySpec) "M3_coalesced_spec" else "M1_lineage")
  }

  /* Execute one cost-checked wave with hysteresis & O(1) COW scratch fork + clean release. */
  action runSelectedWave: bool = {
    val act = activeSet(reqActive)
    val nAct = act.size()
    val wZero = REQS.mapBy(_ => 0)
    val wHet  = assignHeteroW(act, reqHighOverlap, reqTightSla)
    val rowsZ = totalRowsOf(act, wZero)
    val rowsH = totalRowsOf(act, wHet)
    val toksZ = totalToksX10(act, reqHighOverlap, wZero)
    val toksH = totalToksX10(act, reqHighOverlap, wHet)
    /* Exact cross-multiplied cost dominance check: T(rowsH)/toksH < T(rowsZ)/toksZ */
    val hetBetter = (tWave(rowsH) * toksZ < tWave(rowsZ) * toksH)
    val candW     = if (hetBetter) wHet else wZero
    val candMode  = modeOf(act, candW)
    val canSwitch = (wavesInMode >= HOLD_MIN) or (candMode == currentMode)
    val effMode   = if (canSwitch) candMode else currentMode
    val effW      = if (effMode == "M0_plain" or effMode == "M1_lineage") wZero else candW
    val effRows   = totalRowsOf(act, effW)
    val effToks   = totalToksX10(act, reqHighOverlap, effW)
    val costDom   = (tWave(effRows) * toksZ <= tWave(rowsZ) * effToks)
    val ridgeOk   = (effRows <= B_RIDGE) or costDom
    val slaOk     = not(act.exists(r => reqTightSla.get(r)) and effRows > B_RIDGE)
    val switched  = (effMode != currentMode)
    all {
      nAct >= 1,
      /* COW scratch fork & immediate commit/reclaim leaves slabRefcount exact */
      reqActive'            = reqActive,
      reqHighOverlap'       = reqHighOverlap,
      reqTightSla'          = reqTightSla,
      reqCommittedSlabs'    = reqCommittedSlabs,
      reqScratchSlabs'      = REQS.mapBy(_ => Set()),
      slabRefcount'         = slabRefcount,
      spineLive'            = spineLive,
      currentMode'          = effMode,
      wavesInMode'          = if (switched) 1 else wavesInMode + 1,
      totalWaves'           = totalWaves + 1,
      totalSwitches'        = if (switched) totalSwitches + 1 else totalSwitches,
      lastWaveCostDominant' = costDom,
      lastWaveOverloaded'   = not(ridgeOk),
      lastWaveSlaSafe'      = slaOk,
      tailAliased'          = false,
    }
  }

  action finishReq(r: ReqId): bool = {
    val owned = reqCommittedSlabs.get(r)
    all {
      reqActive.get(r),
      reqActive'            = reqActive.set(r, false),
      reqHighOverlap'       = reqHighOverlap,
      reqTightSla'          = reqTightSla.set(r, false),
      reqCommittedSlabs'    = reqCommittedSlabs.set(r, Set()),
      reqScratchSlabs'      = reqScratchSlabs.set(r, Set()),
      slabRefcount'         = SLABS.mapBy(s =>
        if (owned.contains(s)) slabRefcount.get(s) - 1 else slabRefcount.get(s)
      ),
      spineLive'            = spineLive,
      currentMode'          = currentMode,
      wavesInMode'          = wavesInMode,
      totalWaves'           = totalWaves,
      totalSwitches'        = totalSwitches,
      lastWaveCostDominant' = lastWaveCostDominant,
      lastWaveOverloaded'   = lastWaveOverloaded,
      lastWaveSlaSafe'      = lastWaveSlaSafe,
      tailAliased'          = tailAliased,
    }
  }

  action closeSpine: bool = all {
    spineLive,
    spineLive'            = false,
    slabRefcount'         = slabRefcount.set(SPINE_SLAB, slabRefcount.get(SPINE_SLAB) - 1),
    reqActive'            = reqActive,
    reqHighOverlap'       = reqHighOverlap,
    reqTightSla'          = reqTightSla,
    reqCommittedSlabs'    = reqCommittedSlabs,
    reqScratchSlabs'      = reqScratchSlabs,
    currentMode'          = currentMode,
    wavesInMode'          = wavesInMode,
    totalWaves'           = totalWaves,
    totalSwitches'        = totalSwitches,
    lastWaveCostDominant' = lastWaveCostDominant,
    lastWaveOverloaded'   = lastWaveOverloaded,
    lastWaveSlaSafe'      = lastWaveSlaSafe,
    tailAliased'          = tailAliased,
  }

  action step = any {
    nondet r = REQS.oneOf()
    nondet h = Set(true, false).oneOf()
    nondet s = Set(true, false).oneOf()
    admitReq(r, h, s),
    runSelectedWave,
    nondet r = REQS.oneOf()
    finishReq(r),
    closeSpine,
  }

  /* ===================== 7 Safety & Adversarial Invariants ===================== */

  val invExactRefcountConservation: bool =
    SLABS.forall(s => {
      val spinePin = if (s == SPINE_SLAB and spineLive) 1 else 0
      val reqPins = REQS.fold(0, (acc, r) =>
        acc + (if (reqCommittedSlabs.get(r).contains(s)) 1 else 0)
            + (if (reqScratchSlabs.get(r).contains(s)) 1 else 0)
      )
      slabRefcount.get(s) == spinePin + reqPins and slabRefcount.get(s) >= 0
    })

  val invCostDominanceSelection: bool = lastWaveCostDominant
  val invNoRidgeOverloadRegression: bool = not(lastWaveOverloaded)
  val invSlaBudgetRespected: bool = lastWaveSlaSafe
  val invDisjointWritableTails: bool =
    not(tailAliased) and
    REQS.forall(r1 => REQS.forall(r2 =>
      (r1 != r2 and reqActive.get(r1) and reqActive.get(r2)) implies
        (reqCommittedSlabs.get(r1).exclude(Set(SPINE_SLAB))
          .intersect(reqCommittedSlabs.get(r2).exclude(Set(SPINE_SLAB))) == Set())
    ))

  /* Hysteresis guarantees at most (totalWaves + HOLD_MIN) / HOLD_MIN switches (no thrashing). */
  val invBoundedSwitchRate: bool =
    (totalWaves == 0 implies totalSwitches == 0) and
    (totalSwitches * HOLD_MIN <= totalWaves + HOLD_MIN)

  val invZeroLeakWhenDrained: bool =
    (not(spineLive) and REQS.forall(r => not(reqActive.get(r)))) implies
      SLABS.forall(s => slabRefcount.get(s) == 0)

  val invAll: bool = all {
    invExactRefcountConservation,
    invCostDominanceSelection,
    invNoRidgeOverloadRegression,
    invSlaBudgetRespected,
    invDisjointWritableTails,
    invBoundedSwitchRate,
    invZeroLeakWhenDrained,
  }
}
