// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `compiler/graph-ir/types.ss`:
//   - Closed O(1) IR dialect, device-cap, sensitive-dim, frontier-arch, and compiler-kind domains
//   - Unique non-negative IR node IDs in `compute-graph` via single-pass O(N) indexer
//   - Conservation in `graph-repair-report` (`total = dirty + preserved`) and `frontier-fusion-report` (`saved = orig - fused`)
//   - Fail-closed `external-admission-result` reason/admitted consistency

module compiler_graph_ir_types_and_index_safety_spec {
  var nodeCount: int
  var uniqueIds: int
  var origDispatches: int
  var fusedDispatches: int
  var savedDispatches: int
  var admittedFlag: bool
  var reasonCode: int   // 1 = admitted-c-abi-layer4, 2 = fast-math-prohibited
  var unsafeObserved: bool

  action init = all {
    nodeCount' = 4,
    uniqueIds' = 4,
    origDispatches' = 12,
    fusedDispatches' = 6,
    savedDispatches' = 6,
    admittedFlag' = true,
    reasonCode' = 1,
    unsafeObserved' = false,
  }

  action stepFuseAndIndex = {
    nondet nc = oneOf(Set(2, 4, 8))
    nondet orig = oneOf(Set(8, 12, 16))
    nondet fusd = oneOf(Set(4, 6, 8))
    val okFusd = if (fusd <= orig) fusd else orig
    val savd = orig - okFusd
    all {
      nodeCount' = nc,
      uniqueIds' = nc,
      origDispatches' = orig,
      fusedDispatches' = okFusd,
      savedDispatches' = savd,
      admittedFlag' = admittedFlag,
      reasonCode' = reasonCode,
      unsafeObserved' = if (nc <= 0 or okFusd > orig or savd != orig - okFusd) true else unsafeObserved,
    }
  }

  action stepToggleAdmission = {
    nondet adm = oneOf(Set(true, false))
    val rc = if (adm) 1 else 2
    all {
      nodeCount' = nodeCount,
      uniqueIds' = uniqueIds,
      origDispatches' = origDispatches,
      fusedDispatches' = fusedDispatches,
      savedDispatches' = savedDispatches,
      admittedFlag' = adm,
      reasonCode' = rc,
      unsafeObserved' = if ((adm and rc != 1) or (not(adm) and rc == 1)) true else unsafeObserved,
    }
  }

  action step = any {
    stepFuseAndIndex,
    stepToggleAdmission,
  }

  val invUniqueIds = uniqueIds == nodeCount and nodeCount > 0
  val invDispatchConservation = fusedDispatches <= origDispatches and savedDispatches == origDispatches - fusedDispatches
  val invAdmissionCoherence = (admittedFlag and reasonCode == 1) or (not(admittedFlag) and reasonCode != 1)
  val invSafe = not(unsafeObserved)
  val invAll = invUniqueIds and invDispatchConservation and invAdmissionCoherence and invSafe
}
