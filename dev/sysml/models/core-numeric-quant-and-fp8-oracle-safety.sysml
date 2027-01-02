// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumCoreNumericQuantAndFp8OracleSafety {
  private import ScalarValues::*;

  part def CoreNumericQuantAndFp8OracleBoundary {
    attribute sourceModule : String = "models/oracles/core-oracles.ss";
    attribute rejectNonFiniteNumerics : Boolean = true;
    attribute rejectNonPositiveRopeTheta : Boolean = true;
    attribute rejectOobFp8ScaleBlock : Boolean = true;
    attribute rejectShortScaleVector : Boolean = true;
  }

  requirement def CoreNumericQuantAndFp8OracleSafetyReq {
    doc /* Pure-Scheme reference oracles for RMSNorm, SwiGLU, Softmax, RoPE,
           MXFP4, FP16, FP8, Q8_0, and 2D block-scaled FP8 must enforce finite
           inputs, positive RoPE theta, non-negative RMS epsilon, and exact
           scale-vector bounds fail-closed. */
  }
}
