// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package BinaryCursorGgufAndTapeSafety {
  private import ScalarValues::*;

  requirement def BoundedGpuTapePackReq {
    doc /* pack-gpu-dispatch-256b!, pack-gpu-blit-copy-256b!, and pack-gpu-blit-zero-256b! enforce record bounds and reject >12 buffers, >8 immediates, or >64B immediate payloads fail-closed. */
  }

  requirement def BoundedGgufCursorReq {
    doc /* gguf-skip-value, gguf-read-string, gguf-scan-kv!, and gguf-control-token-bytes? enforce slice bounds and valid array element types even for zero-length arrays. */
  }

  requirement def SafeAsciiAndParityReq {
    doc /* u8-put-ascii!, u8-read-cstr, f32-bit-equal?, and f32-within-tol? fail closed on out-of-bounds indices or negative/non-finite tolerances. */
  }

  part def BinaryCursorOpsModule {
    attribute sourcePath : String = "std/ops/binary-cursor-ops.ss";
    attribute recordBytes : Integer = 256;
    attribute maxBuffers : Integer = 12;
    attribute maxImmediates : Integer = 8;
    attribute maxImmediateBytes : Integer = 64;
  }
}
