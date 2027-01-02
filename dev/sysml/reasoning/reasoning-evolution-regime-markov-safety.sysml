// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEvolutionRegimeMarkovSafety {
  requirement def RegimeMarkovBackoffAndSybilSafety {
    doc /* reasoning/evolution/regime-markov-predictor.ss enforces single-pass
         * regime identifier hygiene, O(N) convex lane-weight blending, zero-alloc
         * hash traversals, in-place vector pair sorting, bounded LFU-LRU row caps,
         * and per-peer Sybil quota / local-authority conflict shielding. */
  }

  part def RegimeMarkovPredictor {
    attribute sourcePath : String = "reasoning/evolution/regime-markov-predictor.ss";
    attribute leanProof  : String = "dev/proofs/lean/EmmuConvergenceZeroSpillSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/reasoning_evolution_regime_markov_safety_spec.qnt";
  }
}
