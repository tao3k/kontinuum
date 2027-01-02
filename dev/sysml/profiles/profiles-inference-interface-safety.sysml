// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProfilesInferenceInterfaceSafety {
  requirement def InferenceProfilesInterfaceSealedLutSafety {
    doc /* profiles/inference/interface.ss enforces eager multicore POO
         * materialization, O(1) immutable export-slot LUT lookup over 73
         * canonical profile bindings, and sealed scope-contract conformance. */
  }

  part def InferenceProfilesInterface {
    attribute sourcePath : String = "profiles/inference/interface.ss";
    attribute leanProof  : String = "dev/proofs/lean/Q4kFusedGluHeterogeneousSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/profiles_inference_interface_safety_spec.qnt";
  }
}
