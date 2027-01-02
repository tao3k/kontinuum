// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Split-Limb FNV-1a, Prefix-Block Merkle Hashing, and
// Castagnoli CRC32C Bounds (`std/ops/hash-ops.ss`).

module hash_ops_prefix_and_checksum_safety_spec {
  var tokCap : int
  var outCap : int
  var tokOff : int
  var tokLen : int
  var tpb : int
  var outOff : int
  var blkStride : int
  var blocksWritten : int
  var oobWrites : int
  var invalidRejects : int
  var lastAction : str

  action init = all {
    tokCap' = 16,
    outCap' = 8,
    tokOff' = 0,
    tokLen' = 16,
    tpb' = 4,
    outOff' = 0,
    blkStride' = 4,
    blocksWritten' = 4,
    oobWrites' = 0,
    invalidRejects' = 0,
    lastAction' = "init",
  }

  action hashPrefixWindow(tOff: int, tLen: int, blockSize: int, oOff: int, stride: int): bool = {
    val valid = blockSize > 0 and stride > 0 and tLen > 0 and
                tOff >= 0 and tOff < tokCap and
                oOff >= 0 and oOff < outCap
    val availToks = if (tLen < tokCap - tOff) tLen else tokCap - tOff
    val availOut = if (stride < outCap - oOff) stride else outCap - oOff
    val rawNb = if (valid) (availToks / blockSize) else 0
    val nb = if (rawNb < availOut) rawNb else availOut
    all {
      tokCap' = tokCap,
      outCap' = outCap,
      tokOff' = tOff,
      tokLen' = tLen,
      tpb' = blockSize,
      outOff' = oOff,
      blkStride' = stride,
      blocksWritten' = nb,
      oobWrites' = if (nb > 0 and (oOff + nb > outCap or tOff + nb * blockSize > tokCap)) oobWrites + 1 else oobWrites,
      invalidRejects' = if (not(valid)) invalidRejects + 1 else invalidRejects,
      lastAction' = "hash_prefix_window",
    }
  }

  action step = any {
    hashPrefixWindow(0, 16, 4, 0, 4),
    hashPrefixWindow(4, 12, 4, 1, 3),
    hashPrefixWindow(0, 20, 4, 6, 4),
    hashPrefixWindow(2, 16, 3, 2, 5),
    hashPrefixWindow(-1, 16, 4, 0, 4),
    hashPrefixWindow(0, 16, 4, -1, 4),
    hashPrefixWindow(0, 16, 0, 0, 4),
  }

  val invBoundsSafe : bool =
    blocksWritten >= 0 and
    (blocksWritten == 0 or
      (tokOff >= 0 and outOff >= 0 and tpb > 0 and
       tokOff + blocksWritten * tpb <= tokCap and
       outOff + blocksWritten <= outCap))

  val invZeroOobWrites : bool =
    oobWrites == 0

  val invAll : bool =
    invBoundsSafe and invZeroOobWrites
}
