// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ModelProfileDerivationAndPlanSafety {
  private import ScalarValues::*;

  requirement def ModelProfileGeometryAndPatchReq {
    doc /* derive-model-profile rejects malformed or duplicate patch keys and enforces positive kv-block-bytes, decoupled-ssm slot positivity, and GQA head divisibility. */
  }

  requirement def LowerModelProfileGenerationReq {
    doc /* lower-model-profile rejects negative generations and invalid profile geometry before weight-binding compilation. */
  }

  requirement def LowerModelPlanBoundsReq {
    doc /* lower-model-plan enforces n-layers in [1, 256], non-negative generation, and valid backend/regime symbols without silent clamping. */
  }

  part def ModelProfileObjectsModule {
    attribute sourcePath : String = "models/profile/objects.ss";
    attribute maxPlanLayers : Integer = 256;
  }
}
