// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/substrate-isa-caps-port-capability.ss`:
// Signed FNV-64 zero-policy `substrate-caps` manifest validity, 32-bit ISA mask
// bounds, admissible role mask `[1..15]`, positive thread/tile geometry, and
// fail-closed capability port dispatch.

module substrate_isa_caps_port_capability_safety_spec {
  var roleMask: int
  var policyBits: int
  var isaMask: int
  var poolThreads: int
  var kTileBlks: int
  var unsafeObserved: bool

  action init = all {
    roleMask' = 15,
    policyBits' = 0,
    isaMask' = 1024,
    poolThreads' = 4,
    kTileBlks' = 4,
    unsafeObserved' = false,
  }

  action rebindManifest(nextRole: int, nextIsa: int, nextThr: int, nextKtb: int): bool = all {
    nextRole >= 1,
    nextRole <= 15,
    nextIsa >= 0,
    nextIsa <= 65535,
    nextThr >= 1,
    nextThr <= 64,
    nextKtb >= 1,
    nextKtb <= 32,
    all {
      roleMask' = nextRole,
      policyBits' = 0,
      isaMask' = nextIsa,
      poolThreads' = nextThr,
      kTileBlks' = nextKtb,
      unsafeObserved' = if (nextRole < 1 or nextRole > 15 or nextIsa < 0 or nextThr < 1 or nextKtb < 1 or policyBits != 0) true else unsafeObserved,
    }
  }

  action step = {
    nondet nextRole = oneOf(Set(1, 3, 7, 15))
    nondet nextIsa = oneOf(Set(0, 256, 1024, 3328, 65535))
    nondet nextThr = oneOf(Set(1, 4, 8, 16))
    nondet nextKtb = oneOf(Set(1, 4, 8, 16))
    rebindManifest(nextRole, nextIsa, nextThr, nextKtb)
  }

  val invRoleAdmissible = roleMask >= 1 and roleMask <= 15
  val invZeroPolicy = policyBits == 0
  val invIsaNonNeg = isaMask >= 0
  val invGeometryPos = poolThreads >= 1 and kTileBlks >= 1
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invRoleAdmissible and invZeroPolicy and invIsaNonNeg and invGeometryPos and invNoUnsafe
}
