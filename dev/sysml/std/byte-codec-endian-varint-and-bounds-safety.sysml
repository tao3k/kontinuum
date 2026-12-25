// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ByteCodecEndianVarintAndBoundsSafety {
  private import ScalarValues::*;

  part def ByteCodecOpsPart {
    attribute utf8ValidScalar : Boolean;
    attribute srcLen : Integer;
    attribute hexWritten : Integer;
    attribute bpeInLen : Integer;
    attribute bpeOutLen : Integer;
  }

  requirement def <R1> StrictRfc3629Utf8SingleByteFallback {
    doc /* Reject overlong 2/3/4-byte sequences, UTF-16 surrogates, and > U+10FFFF scalars in utf8-decode-cp-at and utf8-trailing-incomplete-bytes. */
  }

  requirement def <R2> BoundsCheckedUnsafeVectorPrimitives {
    doc /* Enforce exact slice and capacity checks before all unsafe ##u8vector/##s32vector reads and writes across hex, slice, FNV-32, and BPE ops. */
  }

  part byteCodec : ByteCodecOpsPart {
    attribute :>> utf8ValidScalar = true;
    attribute :>> srcLen = 8;
    attribute :>> hexWritten = 16;
    attribute :>> bpeInLen = 4;
    attribute :>> bpeOutLen = 2;
  }
}
