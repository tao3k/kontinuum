// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEvolutionEngineSafety {
  requirement def EvolutionEngineRouteAndReserveSafety {
    doc /* reasoning/evolution/engine.ss enforces fail-closed workspace/reserve
         * configuration, zero-allocation pre-interned admissible route tables,
         * O(1) trust-domain whitelist and route priority selection, and
         * non-hash envelope rejection across atomic epoch transitions. */
  }

  part def EpistemicEvolutionEngine {
    attribute sourcePath : String = "reasoning/evolution/engine.ss";
    attribute leanProof  : String = "dev/proofs/lean/MultiChoiceCowFanout.lean";
    attribute quintSpec  : String = "dev/proofs/quint/reasoning_evolution_engine_safety_spec.qnt";
  }
}
