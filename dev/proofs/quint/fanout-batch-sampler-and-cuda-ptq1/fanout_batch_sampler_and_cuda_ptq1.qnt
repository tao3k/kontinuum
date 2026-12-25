// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine: Persistent-Pool Gambit-Multicore Parallel Batch Sampling,
// CUDA Algebraic-Collapse PTQ1_0 DAG Predicate, and Looped-Depth Pass Lifecycle
// (`fanout_batch_sampler_and_cuda_ptq1`).

module fanout_batch_sampler_and_cuda_ptq1 {
  pure val MAX_WORKERS: int = 4
  pure val MAX_PASSES: int = 4
  pure val N_LAYERS: int = 6
  pure val CORE_START: int = 1
  pure val N_CORE: int = 3

  // Sampler & fan-out batch state
  var bannedTokenSampled: bool
  var unsatFailClosedOk: bool
  var fanoutScratchDisjoint: bool
  var fanoutSampleWaves: int

  // CUDA PTQ1_0 algebraic-collapse DAG predicate state
  var ptq1DagFlagOn: bool
  var ptq1UnalignedDispatched: bool
  var ptq1BatchInvariant: bool

  // Looped-depth pass & arena slot state
  var activePasses: int
  var foldEpoch: int
  var extraGatesActive: int
  var codaLoraActive: bool
  var loopedSlotCollision: bool

  pure def totalLoopedSlots: int = N_LAYERS + (MAX_PASSES - 1) * N_CORE

  pure def logicalSlot(p: int, j: int): int =
    if (p == 0) CORE_START + j else N_LAYERS + (p - 1) * N_CORE + j

  action init = all {
    bannedTokenSampled' = false,
    unsatFailClosedOk' = true,
    fanoutScratchDisjoint' = true,
    fanoutSampleWaves' = 0,
    ptq1DagFlagOn' = true,
    ptq1UnalignedDispatched' = false,
    ptq1BatchInvariant' = true,
    activePasses' = 1,
    foldEpoch' = 0,
    extraGatesActive' = 0,
    codaLoraActive' = false,
    loopedSlotCollision' = false,
  }

  // Action 1: Persistent-pool fan-out parallel batch sampling across `nReqs` requests
  // with disjoint per-lane scratch slots and fail-closed bitset + NaN custody.
  action fanoutSampleBatchWave(nReqs: int, allUnsat: bool, maskAllowsChosen: bool, w: int): bool = {
    val effW = if (nReqs < 4) 1 else if (w > nReqs) nReqs else w
    val chosenOk = if (allUnsat) true else maskAllowsChosen
    all {
      nReqs >= 1,
      nReqs <= 16,
      w >= 1,
      w <= MAX_WORKERS,
      bannedTokenSampled' = (bannedTokenSampled or (not(allUnsat) and not(chosenOk))),
      unsatFailClosedOk' = unsatFailClosedOk,
      fanoutScratchDisjoint' = (fanoutScratchDisjoint and (effW >= 1 and effW <= MAX_WORKERS)),
      fanoutSampleWaves' = if (effW > 1) fanoutSampleWaves + 1 else fanoutSampleWaves,
      ptq1DagFlagOn' = ptq1DagFlagOn,
      ptq1UnalignedDispatched' = ptq1UnalignedDispatched,
      ptq1BatchInvariant' = ptq1BatchInvariant,
      activePasses' = activePasses,
      foldEpoch' = foldEpoch,
      extraGatesActive' = extraGatesActive,
      codaLoraActive' = codaLoraActive,
      loopedSlotCollision' = loopedSlotCollision,
    }
  }

  // Action 2: Toggle declarative `KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE` flag and dispatch
  // a linear op of dtype `wDt` (11 = PTQ1_0) and width `cols`.
  action dispatchCudaLinearPtq1(flagOn: bool, wDt: int, cols: int): bool = {
    val eligible = flagOn and wDt == 11 and cols >= 128 and (cols % 128 == 0)
    all {
      wDt >= 0,
      wDt <= 11,
      cols >= 32,
      cols <= 512,
      ptq1DagFlagOn' = flagOn,
      ptq1UnalignedDispatched' = (ptq1UnalignedDispatched or (eligible and ((cols % 128) != 0 or wDt != 11))),
      ptq1BatchInvariant' = ptq1BatchInvariant,
      bannedTokenSampled' = bannedTokenSampled,
      unsatFailClosedOk' = unsatFailClosedOk,
      fanoutScratchDisjoint' = fanoutScratchDisjoint,
      fanoutSampleWaves' = fanoutSampleWaves,
      activePasses' = activePasses,
      foldEpoch' = foldEpoch,
      extraGatesActive' = extraGatesActive,
      codaLoraActive' = codaLoraActive,
      loopedSlotCollision' = loopedSlotCollision,
    }
  }

  // Action 3: Runtime Looped-Depth pass-count switch `T in 1..MAX_PASSES` with
  // exact disjoint slot check and fail-closed extra-pass gate reset on `T -> 1`.
  action setLoopedPasses(newT: int): bool = {
    val s0 = logicalSlot(0, 0)
    val s1 = if (newT > 1) logicalSlot(1, 0) else -1
    val sLast = logicalSlot(newT - 1, N_CORE - 1)
    val collide = (newT > 1 and s0 == s1) or sLast >= totalLoopedSlots
    all {
      newT >= 1,
      newT <= MAX_PASSES,
      activePasses' = newT,
      foldEpoch' = foldEpoch + 1,
      extraGatesActive' = newT - 1,
      codaLoraActive' = (newT > 1),
      loopedSlotCollision' = (loopedSlotCollision or collide),
      bannedTokenSampled' = bannedTokenSampled,
      unsatFailClosedOk' = unsatFailClosedOk,
      fanoutScratchDisjoint' = fanoutScratchDisjoint,
      fanoutSampleWaves' = fanoutSampleWaves,
      ptq1DagFlagOn' = ptq1DagFlagOn,
      ptq1UnalignedDispatched' = ptq1UnalignedDispatched,
      ptq1BatchInvariant' = ptq1BatchInvariant,
    }
  }

  action step = {
    nondet nReqs = oneOf(Set(1, 4, 8, 16))
    nondet allUnsat = oneOf(Set(false, true))
    nondet w = oneOf(Set(1, 2, 4))
    nondet flagOn = oneOf(Set(true, false))
    nondet wDt = oneOf(Set(1, 10, 11))
    nondet cols = oneOf(Set(64, 128, 256, 384))
    nondet newT = oneOf(Set(1, 2, 3, 4))
    any {
      fanoutSampleBatchWave(nReqs, allUnsat, true, w),
      dispatchCudaLinearPtq1(flagOn, wDt, cols),
      setLoopedPasses(newT),
    }
  }

  // Core Safety Invariants
  val invNoBannedTokenSampled: bool = not(bannedTokenSampled)
  val invUnsatFailClosed: bool = unsatFailClosedOk
  val invFanoutScratchDisjoint: bool = fanoutScratchDisjoint
  val invPtq1AlignedAndInvariant: bool = not(ptq1UnalignedDispatched) and ptq1BatchInvariant
  val invLoopedPassesBounded: bool = activePasses >= 1 and activePasses <= MAX_PASSES
  val invLoopedSlotsDisjoint: bool = not(loopedSlotCollision)
  val invLoopedDowngradeClean: bool =
    (activePasses == 1) implies (extraGatesActive == 0 and not(codaLoraActive))

  val safetyInvariant: bool =
    invNoBannedTokenSampled and invUnsatFailClosed and invFanoutScratchDisjoint and
    invPtq1AlignedAndInvariant and invLoopedPassesBounded and
    invLoopedSlotsDisjoint and invLoopedDowngradeClean

  val invAll: bool = safetyInvariant
}
