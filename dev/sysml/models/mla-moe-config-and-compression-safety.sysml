// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package MlaMoeConfigAndCompressionSafety {
  private import ScalarValues::*;

  requirement def StrictMlaDtypeSlotBytesReq {
    doc /* mla-latent-slot-bytes admits only q8_0 (divisible by 32), f32, f16, and bf16, failing closed to 0 on unknown dtypes. */
  }

  requirement def PositiveCompressionRatioReq {
    doc /* mla-compression-ratio-x100 fails closed to 0 when n-heads, head-dim, or latent-dim is non-positive. */
  }

  requirement def OrthogonalMlaMoeGeometryReq {
    doc /* build-mla-attention-config and build-sparse-moe-config enforce even qk-rope-dim, DSA sink+tail top-k (0 or >= 2), and 1 <= k <= E routing. */
  }

  part def MlaMoeObjectsModule {
    attribute sourcePath : String = "models/mla-moe/objects.ss";
    attribute q8GroupElems : Integer = 32;
    attribute q8GroupBytes : Integer = 34;
  }
}
