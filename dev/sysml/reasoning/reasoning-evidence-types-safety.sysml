// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEvidenceTypesSafety {
  requirement def EvidenceScopeContractAndFastPredicateSafety {
    doc /* reasoning/evidence/types.ss enforces eager POO type materialization,
         * O(1) sealed scope slot lookup, and zero-alloc fail-closed
         * dependency-key and payload predicates. */
  }

  part def ReasoningEvidenceTypeContract {
    attribute sourcePath : String = "reasoning/evidence/types.ss";
    attribute leanProof  : String = "dev/proofs/lean/Stage20MicroCoalesceAndBatchSkipSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/reasoning_evidence_types_safety_spec.qnt";
  }
}
