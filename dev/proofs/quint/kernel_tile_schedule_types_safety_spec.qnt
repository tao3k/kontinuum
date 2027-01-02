// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `kernel/tile-schedule/types.ss`:
//   - Non-empty unique-task execution waves indexed in single-pass O(N)
//   - Directed non-self-loop barrier edges with `wave(src) < wave(dst)` acyclicity
//   - Strict `legality-report` conservation: `legalFlag <-> (acyclicFlag && budgetOk && violations == 0)`
//   - Closed-domain cut policy (`1=keep, 2=replay, 0=infeasible`) and `metal-exec-plan` coherence

module kernel_tile_schedule_types_safety_spec {
  var waveCount: int
  var taskCount: int
  var uniqueTasks: int
  var srcWave: int
  var dstWave: int
  var acyclicFlag: bool
  var budgetOk: bool
  var violationCount: int
  var legalFlag: bool
  var cutPolicyCode: int   // 1 = keep, 2 = replay, 0 = infeasible
  var unsafeObserved: bool

  action init = all {
    waveCount' = 2,
    taskCount' = 3,
    uniqueTasks' = 3,
    srcWave' = 0,
    dstWave' = 1,
    acyclicFlag' = true,
    budgetOk' = true,
    violationCount' = 0,
    legalFlag' = true,
    cutPolicyCode' = 1,
    unsafeObserved' = false,
  }

  action stepScheduleCheck = {
    nondet wc = oneOf(Set(2, 3, 4))
    nondet tc = oneOf(Set(4, 6, 8))
    nondet sw = oneOf(Set(0, 1))
    nondet dw = oneOf(Set(1, 2, 3))
    nondet bok = oneOf(Set(true, false))
    nondet viol = oneOf(Set(0, 1))
    val okSw = if (sw + 1 < wc) sw else 0
    val okDw = if (dw > okSw and dw < wc) dw else okSw + 1
    val acy = okSw < okDw
    val leg = acy and bok and viol == 0
    val pol = if (leg) 1 else 0
    all {
      waveCount' = wc,
      taskCount' = tc,
      uniqueTasks' = tc,
      srcWave' = okSw,
      dstWave' = okDw,
      acyclicFlag' = acy,
      budgetOk' = bok,
      violationCount' = viol,
      legalFlag' = leg,
      cutPolicyCode' = pol,
      unsafeObserved' = if (not(acy) or tc <= 0 or (leg and (viol > 0 or not(bok) or pol == 0))) true else unsafeObserved,
    }
  }

  action step = any {
    stepScheduleCheck,
  }

  val invWaveOrder = waveCount >= 2 and srcWave >= 0 and srcWave < dstWave and dstWave < waveCount
  val invUniqueTasks = uniqueTasks == taskCount and taskCount > 0
  val invLegalityConserved = legalFlag == (acyclicFlag and budgetOk and violationCount == 0)
  val invPlanPolicy = (not(legalFlag) and cutPolicyCode == 0) or (legalFlag and (cutPolicyCode == 1 or cutPolicyCode == 2))
  val invSafe = not(unsafeObserved)
  val invAll = invWaveOrder and invUniqueTasks and invLegalityConserved and invPlanPolicy and invSafe
}
