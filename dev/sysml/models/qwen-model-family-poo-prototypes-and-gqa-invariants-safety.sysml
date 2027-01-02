// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package QwenModelFamilyPooPrototypesAndGqaInvariantsSafety {
  requirement def R_QwenPrototypesGqaAndHybridSsmSafety {
    doc /* models/qwen/objects.ss must eagerly materialize all Qwen POO prototypes,
           enforce GQA head divisibility and hidden-dim product exactness, preserve
           Qwen2/Qwen3 QKV-bias vs QK-norm exclusivity, and validate Qwen3.5 SSM. */
  }
  part def QwenModelFamilyPrototypeRegistry {
    attribute modulePath = "models/qwen/objects.ss";
    attribute proofFile = "dev/proofs/lean/PortableResidencyConvergenceSafety.lean";
    attribute quintSpec = "dev/proofs/quint/qwen_model_family_poo_prototypes_and_gqa_invariants_safety_spec.qnt";
  }
}
