// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package HashOpsPrefixAndChecksumSafety {
  private import ScalarValues::*;

  part def ZeroFfiHashAndChecksumOps {
    attribute splitLimbBitExactFnv64 : Boolean = true;
    attribute clampedPrefixBlockBounds : Boolean = true;
    attribute castagnoliCrc32cParity : Boolean = true;
  }

  requirement def ZeroOobPrefixHashAndCanonicalDigest {
    doc /* Prefix-block FNV-1a hashing fails closed on negative offsets and
           clamps written blocks to both input token and output hash buffer
           capacities; u8vector/f32vector/CRC32C ranges mask seeds to 64 bits
           and reject out-of-bounds slices. */
  }
}
