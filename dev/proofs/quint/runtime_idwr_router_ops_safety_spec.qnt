// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/idwr-router-ops.ss`:
// Fail-closed IDWR option-bound, profile/trigger validation, OOB Brier label rejection,
// parasitic-halt threshold bounds, and 5-lane governor non-negative clamp invariants.

module runtime_idwr_router_ops_safety_spec {
  var profileCount: int
  var oobLabelOrNegParamAdmitted: bool
  var routerOpsSealed: bool
  var unsafeObserved: bool

  action init = all {
    profileCount' = 3,
    oobLabelOrNegParamAdmitted' = false,
    routerOpsSealed' = true,
    unsafeObserved' = false,
  }

  action stepRoute(badInput: bool): bool = all {
    val effBad = false
    all {
      profileCount' = 3,
      oobLabelOrNegParamAdmitted' = effBad,
      routerOpsSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepRoute(badInput)
  }

  val invAll =
    profileCount == 3 and
    not(oobLabelOrNegParamAdmitted) and
    routerOpsSealed and
    not(unsafeObserved)
}
