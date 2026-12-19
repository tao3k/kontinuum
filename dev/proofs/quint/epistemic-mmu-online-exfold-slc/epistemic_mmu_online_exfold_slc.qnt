// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine Model for REQ-EMMU-64..65:
//   Online Adaptive GPU ExFold Router-Centroid Self-Learning, Cross-Wave
//   Hot-Expert SLC Pinning (24 MiB SLC cap) & Zero-Penalty Context Ceiling.

module epistemic_mmu_online_exfold_slc {
  val N_EXPERTS = 256
  val SLC_TOTAL_KIB = 24576
  val SLC_BUDGET_KIB = 18432
  val EXPERT_KIB = 1536
  val MAX_PINNED = 12
  val MAX_FANIN = 4
  val GPU_WALL_US = 178690
  val GDN_BASE_US = 35080
  val ATTN_SLOPE_US_PER_K = 124

  var pinnedCount: int
  var slcWorkingSetKib: int
  var onlineFoldCount: int
  var maxObservedFanin: int
  var coldTargetViolations: int
  var selfCycleViolations: int
  var ctxKTokens: int
  var stage0Hidden: bool

  action init = all {
    pinnedCount' = 4,
    slcWorkingSetKib' = 4 * EXPERT_KIB,
    onlineFoldCount' = 0,
    maxObservedFanin' = 0,
    coldTargetViolations' = 0,
    selfCycleViolations' = 0,
    ctxKTokens' = 32,
    stage0Hidden' = true,
  }

  action stepPromoteSlcExpert = {
    nondet emaHits = oneOf(Set(64, 256, 512, 1024))
    val promote = (emaHits >= 256) and (pinnedCount < MAX_PINNED) and
                  ((pinnedCount + 1) * EXPERT_KIB <= SLC_BUDGET_KIB)
    all {
      pinnedCount' = if (promote) pinnedCount + 1 else pinnedCount,
      slcWorkingSetKib' = if (promote) (pinnedCount + 1) * EXPERT_KIB else slcWorkingSetKib,
      onlineFoldCount' = onlineFoldCount,
      maxObservedFanin' = maxObservedFanin,
      coldTargetViolations' = coldTargetViolations,
      selfCycleViolations' = selfCycleViolations,
      ctxKTokens' = ctxKTokens,
      stage0Hidden' = stage0Hidden,
    }
  }

  action stepEvictSlcExpert = {
    val canEvict = pinnedCount > 1
    all {
      pinnedCount' = if (canEvict) pinnedCount - 1 else pinnedCount,
      slcWorkingSetKib' = if (canEvict) (pinnedCount - 1) * EXPERT_KIB else slcWorkingSetKib,
      onlineFoldCount' = onlineFoldCount,
      maxObservedFanin' = maxObservedFanin,
      coldTargetViolations' = coldTargetViolations,
      selfCycleViolations' = selfCycleViolations,
      ctxKTokens' = ctxKTokens,
      stage0Hidden' = stage0Hidden,
    }
  }

  action stepOnlineRouterCentroidFold = {
    nondet src = oneOf(Set(20, 45, 99, 180))
    nondet dst = oneOf(Set(0, 3, 11, 20, 99))
    nondet cosSim = oneOf(Set(7200, 8600, 9300, 9900))
    nondet minCos = oneOf(Set(8500, 9000, 10000))
    nondet fanUsed = oneOf(Set(0, 1, 3, 4))
    val dstHot = dst < pinnedCount
    val admit = (src != dst) and dstHot and (cosSim >= minCos) and (fanUsed < MAX_FANIN)
    all {
      pinnedCount' = pinnedCount,
      slcWorkingSetKib' = slcWorkingSetKib,
      onlineFoldCount' = if (admit) onlineFoldCount + 1 else onlineFoldCount,
      maxObservedFanin' = if (admit and fanUsed + 1 > maxObservedFanin) fanUsed + 1 else maxObservedFanin,
      coldTargetViolations' = coldTargetViolations + (if (admit and not(dstHot)) 1 else 0),
      selfCycleViolations' = selfCycleViolations + (if (admit and src == dst) 1 else 0),
      ctxKTokens' = ctxKTokens,
      stage0Hidden' = stage0Hidden,
    }
  }

  action stepScaleContextWindow = {
    nondet nextCtx = oneOf(Set(8, 32, 64, 128, 256, 512))
    val stage0Us = GDN_BASE_US + ATTN_SLOPE_US_PER_K * nextCtx
    all {
      pinnedCount' = pinnedCount,
      slcWorkingSetKib' = slcWorkingSetKib,
      onlineFoldCount' = onlineFoldCount,
      maxObservedFanin' = maxObservedFanin,
      coldTargetViolations' = coldTargetViolations,
      selfCycleViolations' = selfCycleViolations,
      ctxKTokens' = nextCtx,
      stage0Hidden' = (stage0Us <= GPU_WALL_US),
    }
  }

  action step = any {
    stepPromoteSlcExpert,
    stepEvictSlcExpert,
    stepOnlineRouterCentroidFold,
    stepScaleContextWindow,
  }

  val inv = and {
    pinnedCount >= 1,
    pinnedCount <= MAX_PINNED,
    slcWorkingSetKib == pinnedCount * EXPERT_KIB,
    slcWorkingSetKib <= SLC_BUDGET_KIB,
    slcWorkingSetKib < SLC_TOTAL_KIB,
    maxObservedFanin <= MAX_FANIN,
    coldTargetViolations == 0,
    selfCycleViolations == 0,
    (ctxKTokens <= 512) implies stage0Hidden,
  }
}
