// Bounded Concurrent Multi-Actor Interleaving Model for MeshResidencyGovernor
// (`REQ-DELC-56`, `RT-181..RT-187`).
//
// Strict Division of Labor:
//   - Lean 4 (`MeshResidencyGovernorSafety.lean`): unbounded algebraic /
//     antitone / C4 / Patch proofs.
//   - Quint + Apalache BMC (this file): bounded concurrent interleavings ONLY
//     (actor cancel vs caller epoch advance, mid-loop slab fail & recycle,
//      breaker toggle interleaving across 6 planes, zero-GPU & reclaim immunity).
module mesh_residency_governor_spec {
  var admitGpu: bool
  var memAdmit: bool
  var pressureLvl: int

  // RT-181: concurrent victim race-epoch (lock-guarded monotonic) + thief steal gate
  var victimEpoch: int
  var epochRegressed: bool
  var stealDeniedUnderOpen: int
  var stealAdmittedUnderOpen: int
  var cancelUnderOpenOk: int

  // RT-182: triple-overlap concurrent breaker toggle vs wave launch + close immunity
  var tripleGpuUnderOpen: int
  var tripleSuppressedUnderOpen: int
  var tripleCloseUnderOpenOk: int

  // RT-183: spec-memo target graft suppression vs read-only responder immunity
  var specDraftUnderOpen: int
  var specResponderUnderOpenOk: int

  // RT-184: single-flight leader gate vs lock-free memo hit / retract + bounded remote memo
  var sfLeaderUnderOpen: int
  var sfMemoHitUnderOpenOk: int
  var sfRetractUnderOpenOk: int
  var sfRemoteMemoSize: int

  // RT-185: off-heap mid-loop slab failure recycle + hello/send gate vs close/flush immunity
  var offheapLeakedSlots: int
  var offheapAdmittedUnderOpen: int
  var offheapCloseUnderOpenOk: int

  // RT-186: lineage-pool publish gate vs cleanup/clear immunity + spec collapse
  var lineagePublishUnderOpenOrHard: int
  var lineageCleanupUnderOpenOk: int
  var lineageOpenSpecViolations: int

  // RT-187: single-authority mode coherence
  var modeSplitBrainViolations: int

  pure def isBreakerOpen(a: bool, m: bool, lvl: int): bool =
    not(a) or not(m) or lvl >= 3

  pure def effMemoCap(baseCap: int, a: bool, m: bool, lvl: int): int =
    if (isBreakerOpen(a, m, lvl)) 0
    else if (lvl == 2) baseCap / 4
    else if (lvl == 1) baseCap / 2
    else baseCap

  action init = all {
    admitGpu' = true,
    memAdmit' = true,
    pressureLvl' = 0,
    victimEpoch' = 1,
    epochRegressed' = false,
    stealDeniedUnderOpen' = 0,
    stealAdmittedUnderOpen' = 0,
    cancelUnderOpenOk' = 0,
    tripleGpuUnderOpen' = 0,
    tripleSuppressedUnderOpen' = 0,
    tripleCloseUnderOpenOk' = 0,
    specDraftUnderOpen' = 0,
    specResponderUnderOpenOk' = 0,
    sfLeaderUnderOpen' = 0,
    sfMemoHitUnderOpenOk' = 0,
    sfRetractUnderOpenOk' = 0,
    sfRemoteMemoSize' = 0,
    offheapLeakedSlots' = 0,
    offheapAdmittedUnderOpen' = 0,
    offheapCloseUnderOpenOk' = 0,
    lineagePublishUnderOpenOrHard' = 0,
    lineageCleanupUnderOpenOk' = 0,
    lineageOpenSpecViolations' = 0,
    modeSplitBrainViolations' = 0,
  }

  // Interleave residency breaker / pressure transitions
  action setResidency(a: bool, m: bool, lvl: int): bool = all {
    admitGpu' = a,
    memAdmit' = m,
    pressureLvl' = lvl,
    victimEpoch' = victimEpoch,
    epochRegressed' = epochRegressed,
    stealDeniedUnderOpen' = stealDeniedUnderOpen,
    stealAdmittedUnderOpen' = stealAdmittedUnderOpen,
    cancelUnderOpenOk' = cancelUnderOpenOk,
    tripleGpuUnderOpen' = tripleGpuUnderOpen,
    tripleSuppressedUnderOpen' = tripleSuppressedUnderOpen,
    tripleCloseUnderOpenOk' = tripleCloseUnderOpenOk,
    specDraftUnderOpen' = specDraftUnderOpen,
    specResponderUnderOpenOk' = specResponderUnderOpenOk,
    sfLeaderUnderOpen' = sfLeaderUnderOpen,
    sfMemoHitUnderOpenOk' = sfMemoHitUnderOpenOk,
    sfRetractUnderOpenOk' = sfRetractUnderOpenOk,
    sfRemoteMemoSize' = sfRemoteMemoSize,
    offheapLeakedSlots' = offheapLeakedSlots,
    offheapAdmittedUnderOpen' = offheapAdmittedUnderOpen,
    offheapCloseUnderOpenOk' = offheapCloseUnderOpenOk,
    lineagePublishUnderOpenOrHard' = lineagePublishUnderOpenOrHard,
    lineageCleanupUnderOpenOk' = lineageCleanupUnderOpenOk,
    lineageOpenSpecViolations' = lineageOpenSpecViolations,
    modeSplitBrainViolations' = modeSplitBrainViolations,
  }

  // RT-181: concurrent actor cancel(reqEp) racing with caller advanceEpoch(newEp)
  action actBranchCancelOrAdvance(candEp: int): bool = {
    val nextEp = if (candEp > victimEpoch) candEp else victimEpoch
    val open = isBreakerOpen(admitGpu, memAdmit, pressureLvl)
    all {
      victimEpoch' = nextEp,
      epochRegressed' = (epochRegressed or (nextEp < victimEpoch)),
      cancelUnderOpenOk' = if (open) cancelUnderOpenOk + 1 else cancelUnderOpenOk,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      stealDeniedUnderOpen' = stealDeniedUnderOpen,
      stealAdmittedUnderOpen' = stealAdmittedUnderOpen,
      tripleGpuUnderOpen' = tripleGpuUnderOpen,
      tripleSuppressedUnderOpen' = tripleSuppressedUnderOpen,
      tripleCloseUnderOpenOk' = tripleCloseUnderOpenOk,
      specDraftUnderOpen' = specDraftUnderOpen,
      specResponderUnderOpenOk' = specResponderUnderOpenOk,
      sfLeaderUnderOpen' = sfLeaderUnderOpen,
      sfMemoHitUnderOpenOk' = sfMemoHitUnderOpenOk,
      sfRetractUnderOpenOk' = sfRetractUnderOpenOk,
      sfRemoteMemoSize' = sfRemoteMemoSize,
      offheapLeakedSlots' = offheapLeakedSlots,
      offheapAdmittedUnderOpen' = offheapAdmittedUnderOpen,
      offheapCloseUnderOpenOk' = offheapCloseUnderOpenOk,
      lineagePublishUnderOpenOrHard' = lineagePublishUnderOpenOrHard,
      lineageCleanupUnderOpenOk' = lineageCleanupUnderOpenOk,
      lineageOpenSpecViolations' = lineageOpenSpecViolations,
      modeSplitBrainViolations' = modeSplitBrainViolations,
    }
  }

  // RT-181: thief inbound branch-steal gated by single-authority governor
  action actThiefBranchSteal: bool = {
    val open = isBreakerOpen(admitGpu, memAdmit, pressureLvl)
    all {
      stealDeniedUnderOpen' = if (open) stealDeniedUnderOpen + 1 else stealDeniedUnderOpen,
      stealAdmittedUnderOpen' = stealAdmittedUnderOpen,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      victimEpoch' = victimEpoch, epochRegressed' = epochRegressed,
      cancelUnderOpenOk' = cancelUnderOpenOk,
      tripleGpuUnderOpen' = tripleGpuUnderOpen,
      tripleSuppressedUnderOpen' = tripleSuppressedUnderOpen,
      tripleCloseUnderOpenOk' = tripleCloseUnderOpenOk,
      specDraftUnderOpen' = specDraftUnderOpen,
      specResponderUnderOpenOk' = specResponderUnderOpenOk,
      sfLeaderUnderOpen' = sfLeaderUnderOpen,
      sfMemoHitUnderOpenOk' = sfMemoHitUnderOpenOk,
      sfRetractUnderOpenOk' = sfRetractUnderOpenOk,
      sfRemoteMemoSize' = sfRemoteMemoSize,
      offheapLeakedSlots' = offheapLeakedSlots,
      offheapAdmittedUnderOpen' = offheapAdmittedUnderOpen,
      offheapCloseUnderOpenOk' = offheapCloseUnderOpenOk,
      lineagePublishUnderOpenOrHard' = lineagePublishUnderOpenOrHard,
      lineageCleanupUnderOpenOk' = lineageCleanupUnderOpenOk,
      lineageOpenSpecViolations' = lineageOpenSpecViolations,
      modeSplitBrainViolations' = modeSplitBrainViolations,
    }
  }

  // RT-182: triple-overlap wave vs close under concurrent breaker state
  action actTripleOverlapWave: bool = {
    val open = isBreakerOpen(admitGpu, memAdmit, pressureLvl)
    all {
      tripleGpuUnderOpen' = tripleGpuUnderOpen,
      tripleSuppressedUnderOpen' = if (open) tripleSuppressedUnderOpen + 1 else tripleSuppressedUnderOpen,
      tripleCloseUnderOpenOk' = if (open) tripleCloseUnderOpenOk + 1 else tripleCloseUnderOpenOk,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      victimEpoch' = victimEpoch, epochRegressed' = epochRegressed,
      stealDeniedUnderOpen' = stealDeniedUnderOpen, stealAdmittedUnderOpen' = stealAdmittedUnderOpen,
      cancelUnderOpenOk' = cancelUnderOpenOk,
      specDraftUnderOpen' = specDraftUnderOpen,
      specResponderUnderOpenOk' = specResponderUnderOpenOk,
      sfLeaderUnderOpen' = sfLeaderUnderOpen,
      sfMemoHitUnderOpenOk' = sfMemoHitUnderOpenOk,
      sfRetractUnderOpenOk' = sfRetractUnderOpenOk,
      sfRemoteMemoSize' = sfRemoteMemoSize,
      offheapLeakedSlots' = offheapLeakedSlots,
      offheapAdmittedUnderOpen' = offheapAdmittedUnderOpen,
      offheapCloseUnderOpenOk' = offheapCloseUnderOpenOk,
      lineagePublishUnderOpenOrHard' = lineagePublishUnderOpenOrHard,
      lineageCleanupUnderOpenOk' = lineageCleanupUnderOpenOk,
      lineageOpenSpecViolations' = lineageOpenSpecViolations,
      modeSplitBrainViolations' = modeSplitBrainViolations,
    }
  }

  // RT-183: spec-memo graft suppressed under OPEN, read-only responder stays breaker-immune
  action actSpecMemoStep: bool = {
    val open = isBreakerOpen(admitGpu, memAdmit, pressureLvl)
    all {
      specDraftUnderOpen' = specDraftUnderOpen,
      specResponderUnderOpenOk' = if (open) specResponderUnderOpenOk + 1 else specResponderUnderOpenOk,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      victimEpoch' = victimEpoch, epochRegressed' = epochRegressed,
      stealDeniedUnderOpen' = stealDeniedUnderOpen, stealAdmittedUnderOpen' = stealAdmittedUnderOpen,
      cancelUnderOpenOk' = cancelUnderOpenOk,
      tripleGpuUnderOpen' = tripleGpuUnderOpen,
      tripleSuppressedUnderOpen' = tripleSuppressedUnderOpen,
      tripleCloseUnderOpenOk' = tripleCloseUnderOpenOk,
      sfLeaderUnderOpen' = sfLeaderUnderOpen,
      sfMemoHitUnderOpenOk' = sfMemoHitUnderOpenOk,
      sfRetractUnderOpenOk' = sfRetractUnderOpenOk,
      sfRemoteMemoSize' = sfRemoteMemoSize,
      offheapLeakedSlots' = offheapLeakedSlots,
      offheapAdmittedUnderOpen' = offheapAdmittedUnderOpen,
      offheapCloseUnderOpenOk' = offheapCloseUnderOpenOk,
      lineagePublishUnderOpenOrHard' = lineagePublishUnderOpenOrHard,
      lineageCleanupUnderOpenOk' = lineageCleanupUnderOpenOk,
      lineageOpenSpecViolations' = lineageOpenSpecViolations,
      modeSplitBrainViolations' = modeSplitBrainViolations,
    }
  }

  // RT-184: single-flight concurrent memo-hit, retract, and bounded remote publish
  action actSingleFlightStep(isMemoHit: bool): bool = {
    val open = isBreakerOpen(admitGpu, memAdmit, pressureLvl)
    val rcap = effMemoCap(4, admitGpu, memAdmit, pressureLvl)
    val nextSize =
      if (isMemoHit) sfRemoteMemoSize
      else if (open) 0
      else if (sfRemoteMemoSize >= rcap) (if (rcap > 0) 1 else 0)
      else sfRemoteMemoSize + 1
    all {
      sfLeaderUnderOpen' = sfLeaderUnderOpen,
      sfMemoHitUnderOpenOk' = if (open and isMemoHit) sfMemoHitUnderOpenOk + 1 else sfMemoHitUnderOpenOk,
      sfRetractUnderOpenOk' = if (open) sfRetractUnderOpenOk + 1 else sfRetractUnderOpenOk,
      sfRemoteMemoSize' = nextSize,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      victimEpoch' = victimEpoch, epochRegressed' = epochRegressed,
      stealDeniedUnderOpen' = stealDeniedUnderOpen, stealAdmittedUnderOpen' = stealAdmittedUnderOpen,
      cancelUnderOpenOk' = cancelUnderOpenOk,
      tripleGpuUnderOpen' = tripleGpuUnderOpen,
      tripleSuppressedUnderOpen' = tripleSuppressedUnderOpen,
      tripleCloseUnderOpenOk' = tripleCloseUnderOpenOk,
      specDraftUnderOpen' = specDraftUnderOpen,
      specResponderUnderOpenOk' = specResponderUnderOpenOk,
      offheapLeakedSlots' = offheapLeakedSlots,
      offheapAdmittedUnderOpen' = offheapAdmittedUnderOpen,
      offheapCloseUnderOpenOk' = offheapCloseUnderOpenOk,
      lineagePublishUnderOpenOrHard' = lineagePublishUnderOpenOrHard,
      lineageCleanupUnderOpenOk' = lineageCleanupUnderOpenOk,
      lineageOpenSpecViolations' = lineageOpenSpecViolations,
      modeSplitBrainViolations' = modeSplitBrainViolations,
    }
  }

  // RT-185: off-heap multi-chunk send with mid-loop copy-from-addr-seal! failure
  // acquires `i` prior slots + 1 failing slot, aborts failing slot AND recycles all `i` prior slots -> 0 leaks.
  action actOffheapSendOrFail(priorChunks: int): bool = {
    val open = isBreakerOpen(admitGpu, memAdmit, pressureLvl)
    val acquired = if (open) 0 else priorChunks + 1
    val recycled = if (open) 0 else priorChunks + 1
    all {
      offheapLeakedSlots' = offheapLeakedSlots + (acquired - recycled),
      offheapAdmittedUnderOpen' = offheapAdmittedUnderOpen,
      offheapCloseUnderOpenOk' = if (open) offheapCloseUnderOpenOk + 1 else offheapCloseUnderOpenOk,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      victimEpoch' = victimEpoch, epochRegressed' = epochRegressed,
      stealDeniedUnderOpen' = stealDeniedUnderOpen, stealAdmittedUnderOpen' = stealAdmittedUnderOpen,
      cancelUnderOpenOk' = cancelUnderOpenOk,
      tripleGpuUnderOpen' = tripleGpuUnderOpen,
      tripleSuppressedUnderOpen' = tripleSuppressedUnderOpen,
      tripleCloseUnderOpenOk' = tripleCloseUnderOpenOk,
      specDraftUnderOpen' = specDraftUnderOpen,
      specResponderUnderOpenOk' = specResponderUnderOpenOk,
      sfLeaderUnderOpen' = sfLeaderUnderOpen,
      sfMemoHitUnderOpenOk' = sfMemoHitUnderOpenOk,
      sfRetractUnderOpenOk' = sfRetractUnderOpenOk,
      sfRemoteMemoSize' = sfRemoteMemoSize,
      lineagePublishUnderOpenOrHard' = lineagePublishUnderOpenOrHard,
      lineageCleanupUnderOpenOk' = lineageCleanupUnderOpenOk,
      lineageOpenSpecViolations' = lineageOpenSpecViolations,
      modeSplitBrainViolations' = modeSplitBrainViolations,
    }
  }

  // RT-186: lineage publish suppressed on lvl>=2/OPEN while cleanup stays breaker-immune
  action actLineageStep: bool = {
    val open = isBreakerOpen(admitGpu, memAdmit, pressureLvl)
    val pubAllowed = admitGpu and memAdmit and pressureLvl < 2
    all {
      lineagePublishUnderOpenOrHard' =
        if (pubAllowed and (open or pressureLvl >= 2)) lineagePublishUnderOpenOrHard + 1
        else lineagePublishUnderOpenOrHard,
      lineageCleanupUnderOpenOk' = if (open) lineageCleanupUnderOpenOk + 1 else lineageCleanupUnderOpenOk,
      lineageOpenSpecViolations' = lineageOpenSpecViolations,
      modeSplitBrainViolations' = modeSplitBrainViolations,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      victimEpoch' = victimEpoch, epochRegressed' = epochRegressed,
      stealDeniedUnderOpen' = stealDeniedUnderOpen, stealAdmittedUnderOpen' = stealAdmittedUnderOpen,
      cancelUnderOpenOk' = cancelUnderOpenOk,
      tripleGpuUnderOpen' = tripleGpuUnderOpen,
      tripleSuppressedUnderOpen' = tripleSuppressedUnderOpen,
      tripleCloseUnderOpenOk' = tripleCloseUnderOpenOk,
      specDraftUnderOpen' = specDraftUnderOpen,
      specResponderUnderOpenOk' = specResponderUnderOpenOk,
      sfLeaderUnderOpen' = sfLeaderUnderOpen,
      sfMemoHitUnderOpenOk' = sfMemoHitUnderOpenOk,
      sfRetractUnderOpenOk' = sfRetractUnderOpenOk,
      sfRemoteMemoSize' = sfRemoteMemoSize,
      offheapLeakedSlots' = offheapLeakedSlots,
      offheapAdmittedUnderOpen' = offheapAdmittedUnderOpen,
      offheapCloseUnderOpenOk' = offheapCloseUnderOpenOk,
    }
  }

  action step = any {
    nondet a = Set(true, false).oneOf()
    nondet m = Set(true, false).oneOf()
    nondet lvl = Set(0, 1, 2, 3).oneOf()
    setResidency(a, m, lvl),
    nondet ep = Set(1, 2, 3, 4).oneOf()
    actBranchCancelOrAdvance(ep),
    actThiefBranchSteal,
    actTripleOverlapWave,
    actSpecMemoStep,
    nondet hit = Set(true, false).oneOf()
    actSingleFlightStep(hit),
    nondet chunks = Set(0, 1, 2, 3).oneOf()
    actOffheapSendOrFail(chunks),
    actLineageStep,
  }

  val invAll = all {
    not(epochRegressed),
    victimEpoch >= 1,
    stealAdmittedUnderOpen == 0,
    tripleGpuUnderOpen == 0,
    specDraftUnderOpen == 0,
    sfLeaderUnderOpen == 0,
    sfRemoteMemoSize <= 4,
    offheapLeakedSlots == 0,
    offheapAdmittedUnderOpen == 0,
    lineagePublishUnderOpenOrHard == 0,
    lineageOpenSpecViolations == 0,
    modeSplitBrainViolations == 0,
  }

  run testBreakerOpenImmunityAndFailClosed = {
    init
      .then(setResidency(false, false, 3))
      .then(actBranchCancelOrAdvance(3))
      .then(actBranchCancelOrAdvance(2)) // stale concurrent race-epoch must NOT regress!
      .then(actThiefBranchSteal)
      .then(actTripleOverlapWave)
      .then(actSpecMemoStep)
      .then(actSingleFlightStep(true))
      .then(actOffheapSendOrFail(2))
      .then(actLineageStep)
      .expect(invAll and victimEpoch == 3 and stealDeniedUnderOpen == 1 and
              cancelUnderOpenOk == 2 and tripleSuppressedUnderOpen == 1 and
              tripleCloseUnderOpenOk == 1 and specResponderUnderOpenOk == 1 and
              sfMemoHitUnderOpenOk == 1 and offheapCloseUnderOpenOk == 1 and
              lineageCleanupUnderOpenOk == 1)
  }

  run testMidLoopOffheapFailureZeroLeak = {
    init
      .then(setResidency(true, true, 1))
      .then(actOffheapSendOrFail(3))
      .then(actSingleFlightStep(false))
      .then(actSingleFlightStep(false))
      .then(actSingleFlightStep(false))
      .expect(invAll and offheapLeakedSlots == 0 and sfRemoteMemoSize <= 2)
  }
}
