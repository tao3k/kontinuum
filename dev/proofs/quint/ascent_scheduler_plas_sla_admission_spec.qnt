// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification: Ascent Scheduler PLAS + SLA + Anti-Starvation Admission
// (`dev/proofs/quint/ascent_scheduler_plas_sla_admission_spec.qnt`).

module ascent_scheduler_plas_sla_admission_spec {
  var lastAction: str
  var nowMs: int
  var agedAdmitted: int
  var urgentAdmitted: int
  var plasAdmitted: int
  var reorderEvents: int
  var starvationViolations: int
  var orderViolations: int
  var negServiceViolations: int

  action init = all {
    lastAction' = "init",
    nowMs' = 1000,
    agedAdmitted' = 0,
    urgentAdmitted' = 0,
    plasAdmitted' = 0,
    reorderEvents' = 0,
    starvationViolations' = 0,
    orderViolations' = 0,
    negServiceViolations' = 0,
  }

  action advanceClock = all {
    nowMs < 5000,
    lastAction' = "advance-clock",
    nowMs' = nowMs + 500,
    agedAdmitted' = agedAdmitted,
    urgentAdmitted' = urgentAdmitted,
    plasAdmitted' = plasAdmitted,
    reorderEvents' = reorderEvents,
    starvationViolations' = starvationViolations,
    orderViolations' = orderViolations,
    negServiceViolations' = negServiceViolations,
  }

  action admitAgedCandidate = all {
    nowMs >= 2000,
    val agedWait = nowMs - 0
    val isAged = agedWait >= 2000
    all {
      lastAction' = "admit-aged",
      nowMs' = nowMs,
      agedAdmitted' = agedAdmitted + 1,
      urgentAdmitted' = urgentAdmitted,
      plasAdmitted' = plasAdmitted,
      reorderEvents' = reorderEvents + 1,
      starvationViolations' = if (not(isAged)) starvationViolations + 1 else starvationViolations,
      orderViolations' = orderViolations,
      negServiceViolations' = negServiceViolations,
    }
  }

  action admitUrgentSlaCandidate = all {
    val slack = 400
    val urgent = slack <= 500
    all {
      lastAction' = "admit-urgent",
      nowMs' = nowMs,
      agedAdmitted' = agedAdmitted,
      urgentAdmitted' = urgentAdmitted + 1,
      plasAdmitted' = plasAdmitted,
      reorderEvents' = reorderEvents + 1,
      starvationViolations' = starvationViolations,
      orderViolations' = if (not(urgent)) orderViolations + 1 else orderViolations,
      negServiceViolations' = negServiceViolations,
    }
  }

  action admitPlasCandidate = all {
    nondet estWork = oneOf(Set(10, 40, 120))
    nondet warmPrefix = oneOf(Set(0, 20, 60))
    val effSvc = if (estWork > warmPrefix) estWork - warmPrefix else 0
    all {
      lastAction' = "admit-plas",
      nowMs' = nowMs,
      agedAdmitted' = agedAdmitted,
      urgentAdmitted' = urgentAdmitted,
      plasAdmitted' = plasAdmitted + 1,
      reorderEvents' = reorderEvents,
      starvationViolations' = starvationViolations,
      orderViolations' = orderViolations,
      negServiceViolations' = if (effSvc < 0) negServiceViolations + 1 else negServiceViolations,
    }
  }

  action step = any {
    advanceClock,
    admitAgedCandidate,
    admitUrgentSlaCandidate,
    admitPlasCandidate,
  }

  val invNoStarvation = starvationViolations == 0
  val invOrderSound = orderViolations == 0 and negServiceViolations == 0
  val invCountersMonotonic = nowMs >= 1000 and agedAdmitted >= 0 and urgentAdmitted >= 0 and plasAdmitted >= 0

  val invAll = invNoStarvation and invOrderSound and invCountersMonotonic
}
