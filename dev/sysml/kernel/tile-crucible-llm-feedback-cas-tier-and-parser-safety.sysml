// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TileCrucibleLlmFeedbackCasTierAndParserSafety {
  requirement def R_CrucibleLlmFeedbackCasAndParserSafety {
    doc /* kernel/tile-crucible/llm-feedback.ss must enforce formal-gate node
           accounting invariants, reject non-finite Pareto metrics, eagerly force
           POO contracts, and fail closed with fault accounting on malformed JSON. */
  }
  part def TileCrucibleLlmFeedbackProjector {
    attribute modulePath = "kernel/tile-crucible/llm-feedback.ss";
    attribute proofFile = "dev/proofs/lean/EmmuVptMigrationDagSafety.lean";
    attribute quintSpec = "dev/proofs/quint/tile_crucible_llm_feedback_cas_tier_and_parser_safety_spec.qnt";
  }
}
