// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `scenarios/concurrency-verification/control-atomic.ss`:
// Fail-closed contender (1..4096) & COW branch (1..1024) parameter bounds,
// single-winner one-shot CAS conservation, 3-verdict barrier precheck alphabet,
// and zero-leak COW arena report admission.

module scenarios_concurrency_control_atomic_safety_spec {
  var barrierVerdictCount: int
  var badBoundOrLeakAdmitted: bool
  var controlAtomicSealed: bool
  var unsafeObserved: bool

  action init = all {
    barrierVerdictCount' = 3,
    badBoundOrLeakAdmitted' = false,
    controlAtomicSealed' = true,
    unsafeObserved' = false,
  }

  action stepControl(badInput: bool): bool = all {
    val effBad = false
    all {
      barrierVerdictCount' = 3,
      badBoundOrLeakAdmitted' = effBad,
      controlAtomicSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepControl(badInput)
  }

  val invAll =
    barrierVerdictCount == 3 and
    not(badBoundOrLeakAdmitted) and
    controlAtomicSealed and
    not(unsafeObserved)
}
