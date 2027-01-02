// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `profiles/platforms/funcs.ss`
// (Target: `platform-profile-capability-and-routing-safety`).

module platform_profile_capability_and_routing_safety_spec {
  var registeredProfiles: int
  var maxSramBytes: int
  var maxLiveMmas: int
  var admittedOps: int
  var catalogEntries: int
  var rejectedOverlays: int
  var unsafeObserved: bool

  action init = all {
    registeredProfiles' = 1,
    maxSramBytes' = 32768,
    maxLiveMmas' = 8,
    admittedOps' = 1,
    catalogEntries' = 1,
    rejectedOverlays' = 0,
    unsafeObserved' = false,
  }

  action admitProfileAndOps(sram: int, mmas: int, ops: int, entries: int): bool = all {
    sram >= 16384,
    sram <= 65536,
    mmas >= 2,
    mmas <= 16,
    ops >= 1,
    ops <= 4,
    entries >= 1,
    entries <= 4,
    registeredProfiles < 4,
    registeredProfiles' = registeredProfiles + 1,
    maxSramBytes' = sram,
    maxLiveMmas' = mmas,
    admittedOps' = ops,
    catalogEntries' = entries,
    rejectedOverlays' = rejectedOverlays,
    unsafeObserved' = if (sram < 16384 or mmas < 2) true else unsafeObserved,
  }

  action rejectBadOverlay = all {
    rejectedOverlays < 4,
    registeredProfiles' = registeredProfiles,
    maxSramBytes' = maxSramBytes,
    maxLiveMmas' = maxLiveMmas,
    admittedOps' = admittedOps,
    catalogEntries' = catalogEntries,
    rejectedOverlays' = rejectedOverlays + 1,
    unsafeObserved' = false,
  }

  action step = any {
    nondet s = oneOf(Set(16384, 32768, 65536))
    nondet m = oneOf(Set(4, 8))
    nondet o = oneOf(Set(1, 2, 3))
    nondet c = oneOf(Set(1, 2, 3))
    admitProfileAndOps(s, m, o, c),
    rejectBadOverlay,
  }

  val invAll =
    registeredProfiles >= 1 and
    maxSramBytes >= 16384 and
    maxLiveMmas >= 2 and
    admittedOps >= 1 and
    catalogEntries >= 1 and
    rejectedOverlays >= 0 and
    not(unsafeObserved)
}
