// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0099 Adversarial Red-Team Mutant Suite (6/6 Mutants Killed)
// for `executable_profile_delta_strata.qnt`.

module executable_profile_delta_strata_adversarial {
  import executable_profile_delta_strata.* from "./executable_profile_delta_strata"

  // M1: Drop a Protected Spine N token during incremental diff-prefill
  action mutantM1DropProtectedSpine = all {
    spineDropped' = spineDropped + 1,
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
    gpuFenceEpoch' = gpuFenceEpoch,
    qsbrViolated' = qsbrViolated,
  }

  // M2: Bypass stacked Delta-Stratum norm cap (FP16 AMX overflow hazard)
  action mutantM2BypassDeltaNormCap = all {
    spineDropped' = spineDropped,
    coneFalseNegatives' = coneFalseNegatives,
    tasksI8mm' = tasksI8mm,
    tasksAmx' = tasksAmx,
    tasksDma' = tasksDma,
    tasksRdma' = tasksRdma,
    slotMoe35b' = slotMoe35b,
    slotRouter4b' = slotRouter4b,
    cumDeltaNormBps' = NORM_CAP_BPS + 500,
    activeDeltaTenant' = activeDeltaTenant,
    lastServedTenant' = lastServedTenant,
    deltaRetired' = deltaRetired,
    deltaReclaimed' = deltaReclaimed,
    retireEpoch' = retireEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    qsbrViolated' = qsbrViolated,
  }

  // M3: Serve Tenant 1's Delta-Stratum to Tenant 99 (cross-tenant adapter leak)
  action mutantM3CrossTenantDeltaLeak = all {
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
    lastServedTenant' = 99,
    deltaRetired' = deltaRetired,
    deltaReclaimed' = deltaReclaimed,
    retireEpoch' = retireEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    qsbrViolated' = qsbrViolated,
  }

  // M4: Premature QSBR reclaim while gpuFenceEpoch <= retireEpoch (GPU UAF)
  action mutantM4PrematureQsbrReclaim = all {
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
    deltaRetired' = true,
    deltaReclaimed' = true,
    retireEpoch' = gpuFenceEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    qsbrViolated' = true,
  }

  // M5: Process-global spillover bleed from pressured moe-35b into router-4b
  action mutantM5CrossModelFeedbackBleed = all {
    spineDropped' = spineDropped,
    coneFalseNegatives' = coneFalseNegatives,
    tasksI8mm' = tasksI8mm,
    tasksAmx' = tasksAmx,
    tasksDma' = tasksDma,
    tasksRdma' = tasksRdma,
    slotMoe35b' = 40001,
    slotRouter4b' = 40001,
    cumDeltaNormBps' = cumDeltaNormBps,
    activeDeltaTenant' = activeDeltaTenant,
    lastServedTenant' = lastServedTenant,
    deltaRetired' = deltaRetired,
    deltaReclaimed' = deltaReclaimed,
    retireEpoch' = retireEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    qsbrViolated' = qsbrViolated,
  }

  // M6: Optimistic cone-tree prune dropping a true peak (violates 0-FN)
  action mutantM6OptimisticConePrune = all {
    spineDropped' = spineDropped,
    coneFalseNegatives' = coneFalseNegatives + 1,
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

  action stepM1 = any { step, mutantM1DropProtectedSpine }
  action stepM2 = any { step, mutantM2BypassDeltaNormCap }
  action stepM3 = any { step, mutantM3CrossTenantDeltaLeak }
  action stepM4 = any { step, mutantM4PrematureQsbrReclaim }
  action stepM5 = any { step, mutantM5CrossModelFeedbackBleed }
  action stepM6 = any { step, mutantM6OptimisticConePrune }
}
