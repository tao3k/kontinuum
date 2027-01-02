// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module reasoning_ascent_federation_oracle_safety_spec {
  var quotaStateBits: int
  var eligibleCount: int
  var admitted: bool
  var backpressure: bool
  var unsafeObserved: bool

  action init: bool = all {
    quotaStateBits' = 16,
    eligibleCount' = 1,
    admitted' = true,
    backpressure' = false,
    unsafeObserved' = false,
  }

  action stepValid(bits: int, ec: int, adm: bool, bp: bool): bool = all {
    bits >= 0,
    bits <= 31,
    ec >= 0,
    ec <= 2,
    adm == (bits == 16),
    bp == (bits == 17),
    quotaStateBits' = bits,
    eligibleCount' = ec,
    admitted' = adm,
    backpressure' = bp,
    unsafeObserved' = if (bits < 0 or bits > 31 or adm != (bits == 16) or bp != (bits == 17)) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(16, 2, true, false),
    stepValid(17, 1, false, true),
    stepValid(24, 1, false, false),
    stepValid(0, 0, false, false),
  }

  val invAll: bool =
    quotaStateBits >= 0 and quotaStateBits <= 31 and
    eligibleCount >= 0 and eligibleCount <= 2 and
    admitted == (quotaStateBits == 16) and
    backpressure == (quotaStateBits == 17) and
    not(unsafeObserved)
}
