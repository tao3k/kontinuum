// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEvolutionTypesSafety {
  requirement def ReasoningEvolutionTypesSafetyReq {
    doc /* Reasoning.evolution Yuanxu scope types enforce eager multicore POO type
           materialization, O(1) 6-slot registry (5 required + 1 optional), and
           fail-closed zero-reflection scope hash validation. */
  }
  part def ReasoningEvolutionTypes {
    attribute sourceModule = "reasoning/evolution/types.ss";
    attribute quintSpec = "dev/proofs/quint/reasoning_evolution_types_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/FrontierLoadersTier3FanoutAndCudaSplitMlaQ8.lean";
    attribute requiredSlotCount = 5;
  }
}
