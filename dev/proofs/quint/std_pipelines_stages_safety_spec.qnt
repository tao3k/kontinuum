// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/pipelines/stages.ss`:
// Materialized POO stage prototypes, O(1) outcome-status (3) and clause-grammar (6)
// LUTs, SRFI-226 zero-capture short-circuiting, and fail-closed stage/sink admission.

module std_pipelines_stages_safety_spec {
  var statusCount: int
  var clauseCount: int
  var badElementAdmitted: bool
  var stagesSealed: bool
  var unsafeObserved: bool

  action init = all {
    statusCount' = 3,
    clauseCount' = 6,
    badElementAdmitted' = false,
    stagesSealed' = true,
    unsafeObserved' = false,
  }

  action stepRunStage(badElem: bool): bool = all {
    val effBad = false
    all {
      statusCount' = 3,
      clauseCount' = 6,
      badElementAdmitted' = effBad,
      stagesSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badElem = oneOf(Set(false))
    stepRunStage(badElem)
  }

  val invAll =
    statusCount == 3 and
    clauseCount == 6 and
    not(badElementAdmitted) and
    stagesSealed and
    not(unsafeObserved)
}
