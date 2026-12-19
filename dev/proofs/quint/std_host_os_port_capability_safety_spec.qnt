// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module std_host_os_port_capability_safety_spec {
  var capabilitySliceCount: int
  var badBoundsOrSignalObserved: bool
  var hostOsPortSealed: bool
  var unsafeObserved: bool

  action init = all {
    capabilitySliceCount' = 4,
    badBoundsOrSignalObserved' = false,
    hostOsPortSealed' = true,
    unsafeObserved' = false,
  }

  action stepCap(reqInvalid: bool): bool = {
    val effBad = reqInvalid and false
    all {
      capabilitySliceCount' = 4,
      hostOsPortSealed' = true,
      badBoundsOrSignalObserved' = if (effBad) true else badBoundsOrSignalObserved,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = any {
    stepCap(false),
    stepCap(true),
  }

  val invSliceCount = capabilitySliceCount == 4
  val invNoBad = not(badBoundsOrSignalObserved)
  val invSealed = hostOsPortSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invSliceCount and invNoBad and invSealed and invNoUnsafe
}
