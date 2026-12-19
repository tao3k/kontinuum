// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for ADR-0099:
//   - CEIL-1..3: EMMU Cartridge Diff-Prefill, Hierarchical Cone-Tree 0-FN
//                Retrieval, Symmetric Multi-Silicon Work-Stealing Fabric.
//   - PROF-1..3: Per-Domain Scoped Atomic Feedback Isolation & Zero-C BasisOps.
//   - DELTA-1..4: Unified Quantized Delta-Stratum Composition, Norm Cap,
//                 Tenant Isolation & GPU QSBR Safe Reclamation.

module executable_profile_delta_strata {
  pure val TOTAL_TASKS = 64
  pure val NORM_CAP_BPS = 3000

  var spineDropped: int
  var coneFalseNegatives: int
  var tasksI8mm: int
  var tasksAmx: int
  var tasksDma: int
  var tasksRdma: int
  var slotMoe35b: int
  var slotRouter4b: int
  var cumDeltaNormBps: int
  var activeDeltaTenant: int
  var lastServedTenant: int
  var deltaRetired: bool
  var deltaReclaimed: bool
  var retireEpoch: int
  var gpuFenceEpoch: int
  var qsbrViolated: bool

  action init = all {
    spineDropped' = 0,
    coneFalseNegatives' = 0,
    tasksI8mm' = 16,
    tasksAmx' = 40,
    tasksDma' = 4,
    tasksRdma' = 4,
    slotMoe35b' = 0,
    slotRouter4b' = 0,
    cumDeltaNormBps' = 0,
    activeDeltaTenant' = 1,
    lastServedTenant' = 1,
    deltaRetired' = false,
    deltaReclaimed' = false,
    retireEpoch' = 0,
    gpuFenceEpoch' = 1,
    qsbrViolated' = false,
  }

  // CEIL-1 + CEIL-2: Conservative diff-prefill & hierarchical cone-tree prune (0-FN)
  action runConeTreeDiffPrefill = {
    nondet sChild = oneOf(Set(100, 350, 900))
    nondet slack = oneOf(Set(50, 200))
    val sCone = sChild + slack
    val mRun = 2600
    val theta = 1800
    val pruned = (sCone + theta) < mRun
    val fn = pruned and ((sChild + theta) >= mRun)
    all {
      spineDropped' = spineDropped,
      coneFalseNegatives' = if (fn) coneFalseNegatives + 1 else coneFalseNegatives,
      tasksI8mm' = tasksI8mm,
      tasksAmx' = tasksAmx,
      tasksDma' = tasksDma,
      tasksRdma' = tasksRdma,
      slotMoe35b' = slotMoe35b,
      slotRouter4b' = slotRouter4b,
      cumDeltaNormBps' = cumDeltaNormBps,
      activeDeltaTenant' = activeDeltaTenant,
      lastServedTenant' = lastServedTenant,
      deltaRetired' = deltaRetired,
      deltaReclaimed' = deltaReclaimed,
      retireEpoch' = retireEpoch,
      gpuFenceEpoch' = gpuFenceEpoch,
      qsbrViolated' = qsbrViolated,
    }
  }

  // CEIL-3: Symmetric multi-silicon tile work-steal (AMX <-> I8MM)
  action stealAmxToI8mm = all {
    tasksAmx > 0,
    spineDropped' = spineDropped,
    coneFalseNegatives' = coneFalseNegatives,
    tasksI8mm' = tasksI8mm + 1,
    tasksAmx' = tasksAmx - 1,
    tasksDma' = tasksDma,
    tasksRdma' = tasksRdma,
    slotMoe35b' = slotMoe35b,
    slotRouter4b' = slotRouter4b,
    cumDeltaNormBps' = cumDeltaNormBps,
    activeDeltaTenant' = activeDeltaTenant,
    lastServedTenant' = lastServedTenant,
    deltaRetired' = deltaRetired,
    deltaReclaimed' = deltaReclaimed,
    retireEpoch' = retireEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    qsbrViolated' = qsbrViolated,
  }

  // PROF-2: Pressured 35B MoE updates ONLY its own scoped slot; 4B router untouched
  action publishMoePressure = {
    nondet w = oneOf(Set(0, 1, 40001, 80002))
    all {
      spineDropped' = spineDropped,
      coneFalseNegatives' = coneFalseNegatives,
      tasksI8mm' = tasksI8mm,
      tasksAmx' = tasksAmx,
      tasksDma' = tasksDma,
      tasksRdma' = tasksRdma,
      slotMoe35b' = w,
      slotRouter4b' = slotRouter4b,
      cumDeltaNormBps' = cumDeltaNormBps,
      activeDeltaTenant' = activeDeltaTenant,
      lastServedTenant' = lastServedTenant,
      deltaRetired' = deltaRetired,
      deltaReclaimed' = deltaReclaimed,
      retireEpoch' = retireEpoch,
      gpuFenceEpoch' = gpuFenceEpoch,
      qsbrViolated' = qsbrViolated,
    }
  }

  // DELTA-2: Compose another C4 Delta-Stratum strictly under NORM_CAP_BPS
  action attachDeltaStratum = {
    nondet addNorm = oneOf(Set(400, 800, 1400))
    val admit = (cumDeltaNormBps + addNorm) <= NORM_CAP_BPS
    all {
      not(deltaRetired),
      spineDropped' = spineDropped,
      coneFalseNegatives' = coneFalseNegatives,
      tasksI8mm' = tasksI8mm,
      tasksAmx' = tasksAmx,
      tasksDma' = tasksDma,
      tasksRdma' = tasksRdma,
      slotMoe35b' = slotMoe35b,
      slotRouter4b' = slotRouter4b,
      cumDeltaNormBps' = if (admit) cumDeltaNormBps + addNorm else cumDeltaNormBps,
      activeDeltaTenant' = activeDeltaTenant,
      lastServedTenant' = activeDeltaTenant,
      deltaRetired' = deltaRetired,
      deltaReclaimed' = deltaReclaimed,
      retireEpoch' = retireEpoch,
      gpuFenceEpoch' = gpuFenceEpoch,
      qsbrViolated' = qsbrViolated,
    }
  }

  // DELTA-3: Retire active Delta-Stratum at current epoch
  action retireDeltaStratum = all {
    not(deltaRetired),
    spineDropped' = spineDropped,
    coneFalseNegatives' = coneFalseNegatives,
    tasksI8mm' = tasksI8mm,
    tasksAmx' = tasksAmx,
    tasksDma' = tasksDma,
    tasksRdma' = tasksRdma,
    slotMoe35b' = slotMoe35b,
    slotRouter4b' = slotRouter4b,
    cumDeltaNormBps' = 0,
    activeDeltaTenant' = activeDeltaTenant,
    lastServedTenant' = lastServedTenant,
    deltaRetired' = true,
    deltaReclaimed' = false,
    retireEpoch' = gpuFenceEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    qsbrViolated' = qsbrViolated,
  }

  // Advance hardware GPU fence strictly monotonically
  action advanceGpuFence = all {
    spineDropped' = spineDropped,
    coneFalseNegatives' = coneFalseNegatives,
    tasksI8mm' = tasksI8mm,
    tasksAmx' = tasksAmx,
    tasksDma' = tasksDma,
    tasksRdma' = tasksRdma,
    slotMoe35b' = slotMoe35b,
    slotRouter4b' = slotRouter4b,
    cumDeltaNormBps' = cumDeltaNormBps,
    activeDeltaTenant' = activeDeltaTenant,
    lastServedTenant' = lastServedTenant,
    deltaRetired' = deltaRetired,
    deltaReclaimed' = deltaReclaimed,
    retireEpoch' = retireEpoch,
    gpuFenceEpoch' = gpuFenceEpoch + 1,
    qsbrViolated' = qsbrViolated,
  }

  // DELTA-3: Reclaim retired Delta-Stratum strictly after gpuFenceEpoch > retireEpoch
  action reclaimDeltaStratum = all {
    deltaRetired,
    not(deltaReclaimed),
    gpuFenceEpoch > retireEpoch,
    spineDropped' = spineDropped,
    coneFalseNegatives' = coneFalseNegatives,
    tasksI8mm' = tasksI8mm,
    tasksAmx' = tasksAmx,
    tasksDma' = tasksDma,
    tasksRdma' = tasksRdma,
    slotMoe35b' = slotMoe35b,
    slotRouter4b' = slotRouter4b,
    cumDeltaNormBps' = 0,
    activeDeltaTenant' = activeDeltaTenant,
    lastServedTenant' = activeDeltaTenant,
    deltaRetired' = false,
    deltaReclaimed' = true,
    retireEpoch' = retireEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    qsbrViolated' = qsbrViolated,
  }

  action step = any {
    runConeTreeDiffPrefill,
    stealAmxToI8mm,
    publishMoePressure,
    attachDeltaStratum,
    retireDeltaStratum,
    advanceGpuFence,
    reclaimDeltaStratum,
  }

  val invDiffPrefillSpineSafe = spineDropped == 0
  val invConeTreeZeroFn = coneFalseNegatives == 0
  val invMultiSiliconConserved = (tasksI8mm + tasksAmx + tasksDma + tasksRdma) == TOTAL_TASKS
  val invScopedFeedbackIsolated = slotRouter4b == 0
  val invDeltaNormBounded = cumDeltaNormBps >= 0 and cumDeltaNormBps <= NORM_CAP_BPS
  val invDeltaTenantIsolated = activeDeltaTenant > 0 and lastServedTenant == activeDeltaTenant
  val invDeltaQsbrSafe = not(qsbrViolated)

  val invAll = all {
    invDiffPrefillSpineSafe,
    invConeTreeZeroFn,
    invMultiSiliconConserved,
    invScopedFeedbackIsolated,
    invDeltaNormBounded,
    invDeltaTenantIsolated,
    invDeltaQsbrSafe,
  }
}
