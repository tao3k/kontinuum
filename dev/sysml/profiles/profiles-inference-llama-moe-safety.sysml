// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProfilesInferenceLlamaMoeSafety {
  requirement def LlamaMoeProfileLutAndPlanSafety {
    doc /* profiles/inference/llama-moe.ss enforces eager JSON-POO prototype
         * materialization, O(1) pre-lowered canonical LUT, and fail-closed
         * backend, regime, layer-count, and generation validation. */
  }

  part def LlamaMoeProfileSpec {
    attribute sourcePath : String = "profiles/inference/llama-moe.ss";
    attribute leanProof  : String = "dev/proofs/lean/ClosedLoopDagSplitKAndCustody.lean";
    attribute quintSpec  : String = "dev/proofs/quint/profiles_inference_llama_moe_safety_spec.qnt";
  }
}
