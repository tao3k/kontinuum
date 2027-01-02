// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `profiles/platforms/types.ss`:
// Platform adaptation tier closure, unique model catalog keys, non-negative
// finite softcap, and strictly positive finite kernel cost scaling factors.

module profiles_platforms_catalog_and_factor_types_safety_spec {
  var tierIdx: int
  var softcapX100: int
  var narrowX100: int
  var zshiftX100: int
  var fp32EpiX100: int
  var uniqueKeys: bool
  var unsafeObserved: bool

  action init = all {
    tierIdx' = 0,
    softcapX100' = 0,
    narrowX100' = 100,
    zshiftX100' = 78,
    fp32EpiX100' = 103,
    uniqueKeys' = true,
    unsafeObserved' = false,
  }

  action selectPlatform = {
    nondet idx = oneOf(Set(0, 1, 2))
    val sc = if (idx == 0) 0 else if (idx == 1) 0 else 5000
    val nf = if (idx == 0) 100 else if (idx == 1) 88 else 92
    val zf = 78
    val ef = 103
    all {
      tierIdx' = idx,
      softcapX100' = sc,
      narrowX100' = nf,
      zshiftX100' = zf,
      fp32EpiX100' = ef,
      uniqueKeys' = true,
      unsafeObserved' = if (idx < 0 or idx > 2 or sc < 0 or nf <= 0 or zf <= 0 or ef <= 0 or not(uniqueKeys)) true else unsafeObserved,
    }
  }

  action step = selectPlatform

  val invAll =
    not(unsafeObserved) and
    tierIdx >= 0 and
    tierIdx <= 2 and
    softcapX100 >= 0 and
    narrowX100 > 0 and
    zshiftX100 > 0 and
    fp32EpiX100 > 0 and
    uniqueKeys
}
