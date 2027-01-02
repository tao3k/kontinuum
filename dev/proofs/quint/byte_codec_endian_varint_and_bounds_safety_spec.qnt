// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/ops/byte-codec-ops.ss`.

module byte_codec_endian_varint_and_bounds_safety_spec {
  var utf8ValidScalar : bool
  var srcLen : int         // >= 0
  var hexWritten : int     // == 2 * srcLen
  var bpeInLen : int       // >= 0
  var bpeOutLen : int      // 0..bpeInLen
  var unsafeObserved : bool

  val invAll : bool =
    and {
      srcLen >= 0,
      hexWritten == 2 * srcLen,
      bpeInLen >= 0,
      bpeOutLen >= 0,
      bpeOutLen <= bpeInLen,
      not(unsafeObserved),
    }

  action init = all {
    utf8ValidScalar' = true,
    srcLen' = 0,
    hexWritten' = 0,
    bpeInLen' = 0,
    bpeOutLen' = 0,
    unsafeObserved' = false,
  }

  action encodeHexSliceStep(n: int, okUtf8: bool): bool = all {
    n >= 0,
    n <= 32,
    utf8ValidScalar' = okUtf8,
    srcLen' = n,
    hexWritten' = 2 * n,
    bpeInLen' = bpeInLen,
    bpeOutLen' = bpeOutLen,
    unsafeObserved' = if (srcLen < 0) true else unsafeObserved,
  }

  action mergeBpeStep(inN: int, outN: int): bool = all {
    inN >= 1,
    inN <= 16,
    outN >= 1,
    outN <= inN,
    bpeInLen' = inN,
    bpeOutLen' = outN,
    utf8ValidScalar' = utf8ValidScalar,
    srcLen' = srcLen,
    hexWritten' = hexWritten,
    unsafeObserved' = false,
  }

  action step = any {
    nondet n = oneOf(Set(0, 4, 16))
    nondet okUtf8 = oneOf(Set(true, false))
    encodeHexSliceStep(n, okUtf8),
    nondet inN = oneOf(Set(2, 4, 8))
    nondet outN = oneOf(Set(1, 2))
    mergeBpeStep(inN, outN),
  }
}
