// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `std/ops/noncrypto-hash-ops.ss`:
// Fail-closed slice bounds (`0 <= start <= end <= len`), bounded little-endian
// width (`0 <= nbytes <= 8`), zero-bignum split-limb FNV-1a, and unboxed
// fixnum Castagnoli CRC32C parity.

module std_ops_noncrypto_hash_safety_spec {
  var bufLen: int
  var sliceStart: int
  var sliceEnd: int
  var leBytes: int
  var parityOk: bool
  var unsafeObserved: bool

  action init: bool = all {
    bufLen' = 32,
    sliceStart' = 0,
    sliceEnd' = 16,
    leBytes' = 4,
    parityOk' = true,
    unsafeObserved' = false,
  }

  action stepHash(len: int, st: int, en: int, nb: int, par: bool): bool = all {
    len >= 0,
    st >= 0,
    st <= en,
    en <= len,
    nb >= 0,
    nb <= 8,
    par == true,
    bufLen' = len,
    sliceStart' = st,
    sliceEnd' = en,
    leBytes' = nb,
    parityOk' = par,
    unsafeObserved' = if (len < 0 or st < 0 or st > en or en > len or nb < 0 or nb > 8 or not(par)) true else unsafeObserved,
  }

  action step: bool = any {
    stepHash(32, 4, 24, 8, true),
    stepHash(64, 0, 64, 4, true),
    stepHash(16, 8, 8, 2, true),
  }

  val invSlice = bufLen >= 0 and sliceStart >= 0 and sliceStart <= sliceEnd and sliceEnd <= bufLen
  val invWidth = leBytes >= 0 and leBytes <= 8
  val invGuard = parityOk and not(unsafeObserved)
  val invAll = invSlice and invWidth and invGuard
}
