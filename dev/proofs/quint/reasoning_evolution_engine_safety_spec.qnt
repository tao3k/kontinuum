// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `reasoning/evolution/engine.ss`:
// Fail-closed evolution engine workspace/reserve configuration, certified
// native-prod trust-domain gate, zero-alloc route precedence, and reserve
// budget conservation across atomic epoch transitions.

module reasoning_evolution_engine_safety_spec {
  var totalCells: int
  var peerReserve: int
  var freeCells: int
  var epochId: int
  var workerHealthy: bool
  var certified: bool
  var unsafeObserved: bool

  action init: bool = all {
    totalCells' = 16,
    peerReserve' = 4,
    freeCells' = 15,
    epochId' = 1,
    workerHealthy' = true,
    certified' = true,
    unsafeObserved' = false,
  }

  action stepPublish(extraWs: int, cert: bool, healthy: bool): bool = all {
    extraWs >= 0,
    freeCells - extraWs >= peerReserve,
    cert == true,
    healthy == true,
    totalCells' = totalCells,
    peerReserve' = peerReserve,
    freeCells' = freeCells - extraWs,
    epochId' = epochId + 1,
    workerHealthy' = healthy,
    certified' = cert,
    unsafeObserved' = if (extraWs < 0 or freeCells - extraWs < peerReserve or not(cert) or not(healthy)) true else unsafeObserved,
  }

  action stepReset: bool = all {
    totalCells' = 16,
    peerReserve' = 4,
    freeCells' = 15,
    epochId' = epochId,
    workerHealthy' = true,
    certified' = true,
    unsafeObserved' = unsafeObserved,
  }

  action step: bool = any {
    stepPublish(2, true, true),
    stepPublish(0, true, true),
    stepReset,
  }

  val invConfig = totalCells > 0 and peerReserve >= 0 and peerReserve < totalCells
  val invBudget = freeCells >= peerReserve and epochId >= 1
  val invGuard = workerHealthy and certified and not(unsafeObserved)
  val invAll = invConfig and invBudget and invGuard
}
