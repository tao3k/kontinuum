// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEpochQuorumConsensusSafety {
  requirement def ReasoningEpochQuorumConsensusSafetyReq {
    doc /* Multi-region Byzantine epoch quorum consensus enforces 10 sealed
           policy invariants, O(1) tenant validator authorization, equivocation
           purge and containment, chained seal digest verification, and strict
           monotonic epoch replay rejection. */
  }
  part def EpochQuorumConsensus {
    attribute sourceModule = "reasoning/evolution/epoch-quorum-consensus.ss";
    attribute quintSpec = "dev/proofs/quint/reasoning_epoch_quorum_consensus_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/GraphKvRecoveryDemand.lean";
    attribute frozenInvariantCount = 10;
  }
}
