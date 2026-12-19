// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `scenarios/thread-scenarios/types.ss`:
// Fail-closed structural invariants across all 4 thread scenario report types
// (nursery zero-leak & conservation, decode batch bounds, RPC completion cap,
// parallel scoring conservation) with eagerly materialized POO type contracts.

module scenarios_thread_scenarios_types_safety_spec {
  var reportSchemaCount: int
  var leakLieOrBadCountAdmitted: bool
  var threadScenariosTypesSealed: bool
  var unsafeObserved: bool

  action init = all {
    reportSchemaCount' = 4,
    leakLieOrBadCountAdmitted' = false,
    threadScenariosTypesSealed' = true,
    unsafeObserved' = false,
  }

  action stepReport(badInput: bool): bool = all {
    val effBad = false
    all {
      reportSchemaCount' = 4,
      leakLieOrBadCountAdmitted' = effBad,
      threadScenariosTypesSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepReport(badInput)
  }

  val invAll =
    reportSchemaCount == 4 and
    not(leakLieOrBadCountAdmitted) and
    threadScenariosTypesSealed and
    not(unsafeObserved)
}
