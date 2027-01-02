// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningLineageReplayGuardSafety {
  requirement def ReasoningLineageReplayGuardSafetyReq {
    doc /* Lineage replay guard enforces all 10 sealed policy invariants,
           O(1) per-tenant DID authorization sets, lock-protected drift
           windows, atomic checkpoint sequencing, and fail-closed hysteresis,
           cooldown, and anti-history-rewrite gates. */
  }
  part def LineageReplayGuard {
    attribute sourceModule = "reasoning/evolution/lineage-replay-guard.ss";
    attribute quintSpec = "dev/proofs/quint/reasoning_lineage_replay_guard_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/SymbolicRoutingAndBoundedPolicyEvolutionSafety.lean";
    attribute sealedInvariantCount = 10;
  }
}
