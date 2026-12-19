// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `reasoning/evolution/ensemble-federation.ss`:
// Sealed GossipSub overlay policy invariants, sub-cluster partition & 1-hop
// bridge admission, and sovereign defederation fail-closed Stage 0 isolation.

module reasoning_evolution_ensemble_federation_safety_spec {
  var stateCode: int
  var degreeLow: int
  var degreeD: int
  var degreeHigh: int
  var maxPhysMb: int
  var allowDefedImport: bool
  var unsafeObserved: bool

  action init = all {
    stateCode' = 1,
    degreeLow' = 2,
    degreeD' = 4,
    degreeHigh' = 6,
    maxPhysMb' = 512,
    allowDefedImport' = false,
    unsafeObserved' = false,
  }

  action stepOverlay = {
    nondet sc = oneOf(Set(1, 2, 3))
    nondet dl = oneOf(Set(1, 2))
    nondet dd = oneOf(Set(2, 4))
    nondet dh = oneOf(Set(4, 6, 8))
    nondet mp = oneOf(Set(256, 512))
    val okDeg = (dl <= dd and dd <= dh)
    val effD = if (okDeg) dd else dl
    val effH = if (okDeg) dh else dl
    all {
      stateCode' = sc,
      degreeLow' = dl,
      degreeD' = effD,
      degreeHigh' = effH,
      maxPhysMb' = mp,
      allowDefedImport' = false,
      unsafeObserved' = if (sc < 1 or sc > 3 or dl < 1 or dl > effD or effD > effH or mp <= 0 or mp > 512) true else unsafeObserved,
    }
  }

  action step = stepOverlay

  val invAll = all {
    stateCode >= 1,
    stateCode <= 3,
    degreeLow >= 1,
    degreeLow <= degreeD,
    degreeD <= degreeHigh,
    maxPhysMb > 0,
    maxPhysMb <= 512,
    not(allowDefedImport),
    not(unsafeObserved),
  }
}
