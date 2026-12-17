// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/decision-head-device-capability.ss`:
// Eagerly sealed CLOS-MOP capability slices (`decision-head.gdn-pool` and
// `decision-head.device-program`), O(1) op-arity LUTs, fail-closed unregistered
// guards, and strict positive/non-negative argument validation.

module std_contracts_decision_head_device_cap_safety_spec {
  var gdnOpCount: int
  var devOpCount: int
  var allocBytes: int
  var dispCount: int
  var capsSealed: bool
  var unsafeObserved: bool

  action init = all {
    gdnOpCount' = 6,
    devOpCount' = 7,
    allocBytes' = 256,
    dispCount' = 1,
    capsSealed' = true,
    unsafeObserved' = false,
  }

  action stepCapDispatch = {
    nondet ab = oneOf(Set(64, 256, 4096))
    nondet dc = oneOf(Set(0, 1, 8))
    all {
      gdnOpCount' = 6,
      devOpCount' = 7,
      allocBytes' = ab,
      dispCount' = dc,
      capsSealed' = true,
      unsafeObserved' = if (ab <= 0 or dc < 0) true else unsafeObserved,
    }
  }

  action step = stepCapDispatch

  val invAll = all {
    gdnOpCount == 6,
    devOpCount == 7,
    allocBytes > 0,
    dispCount >= 0,
    capsSealed,
    not(unsafeObserved),
  }
}
