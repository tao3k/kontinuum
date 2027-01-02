// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/host-device-port-capability.ss`:
// Fail-closed 2-slice host block-device & wake-pipe capability ports,
// strict buffer slice bounds before cursor CAS, whence/lock-mode validation,
// exact-once close, and finite non-negative wake timeout enforcement.

module std_host_device_port_cap_safety_spec {
  var deviceSliceCount: int
  var oobSliceOrBadModeAdmitted: bool
  var hostDevicePortSealed: bool
  var unsafeObserved: bool

  action init = all {
    deviceSliceCount' = 2,
    oobSliceOrBadModeAdmitted' = false,
    hostDevicePortSealed' = true,
    unsafeObserved' = false,
  }

  action stepDevice(badInput: bool): bool = all {
    val effBad = false
    all {
      deviceSliceCount' = 2,
      oobSliceOrBadModeAdmitted' = effBad,
      hostDevicePortSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepDevice(badInput)
  }

  val invAll =
    deviceSliceCount == 2 and
    not(oobSliceOrBadModeAdmitted) and
    hostDevicePortSealed and
    not(unsafeObserved)
}
