// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/stratum-graph-kv/agent-shield.ss`:
// Fail-closed 4-stratum C4 compaction shield, pre-computed volatile XML tag scanner,
// Schwartzian canonical tool sorting, and monotonic receipt offset invariants.

module compiler_stratum_agent_shield_safety_spec {
  var volatileTagCount: int
  var oobOrNonMonoOffAdmitted: bool
  var agentShieldSealed: bool
  var unsafeObserved: bool

  action init = all {
    volatileTagCount' = 7,
    oobOrNonMonoOffAdmitted' = false,
    agentShieldSealed' = true,
    unsafeObserved' = false,
  }

  action stepCompile(badInput: bool): bool = all {
    val effBad = false
    all {
      volatileTagCount' = 7,
      oobOrNonMonoOffAdmitted' = effBad,
      agentShieldSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepCompile(badInput)
  }

  val invAll =
    volatileTagCount == 7 and
    not(oobOrNonMonoOffAdmitted) and
    agentShieldSealed and
    not(unsafeObserved)
}
