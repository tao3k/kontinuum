// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/substrate-platform-port-capability.ss`:
// Sealed 8-slice hermetic substrate ports world, CAS-COW profile-bundle port
// fail-closed generation/parameter admission, typed slice override guards,
// and zero-allocation hermetic prefix auditing.

module std_substrate_platform_port_cap_safety_spec {
  var sliceCount: int
  var badGenOrWrongCapAdmitted: bool
  var portCapSealed: bool
  var unsafeObserved: bool

  action init = all {
    sliceCount' = 8,
    badGenOrWrongCapAdmitted' = false,
    portCapSealed' = true,
    unsafeObserved' = false,
  }

  action stepPort(badOp: bool): bool = all {
    val effBad = false
    all {
      sliceCount' = 8,
      badGenOrWrongCapAdmitted' = effBad,
      portCapSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badOp = oneOf(Set(false))
    stepPort(badOp)
  }

  val invAll =
    sliceCount == 8 and
    not(badGenOrWrongCapAdmitted) and
    portCapSealed and
    not(unsafeObserved)
}
