// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerIdwrMeshDepthWidthSafety {
  requirement def DepthWidthWavefrontAndFiniteParitySafety {
    doc /* server/http-plane/features/cluster-gateway/depth-width-wavefront.ss enforces fail-closed
         * depth-width controller bounds, early-exit confidence thresholds,
         * delimited-continuation tail-resume parity validity, and unboxed
         * flonum equal-length finite activation relative-PPM checks. */
  }

  part def DepthWidthWavefrontControllerEngine {
    attribute sourcePath : String = "server/http-plane/features/cluster-gateway/depth-width-wavefront.ss";
    attribute leanProof  : String = "dev/proofs/lean/SingleHostNeonActivationsQsaAndParallelWaveSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/server_idwr_mesh_depth_width_safety_spec.qnt";
  }
}
