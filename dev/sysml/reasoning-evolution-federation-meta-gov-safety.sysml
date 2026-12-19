// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEvolutionFederationMetaGovSafety {
  requirement def FederationMetaGovReq {
    doc /* Domain 13 POO federation meta-governance policy with 10 frozen zero-trust invariants,
         * wait-free atomic O(1) counters, SRFI-226 zero-byte rejection gates, Byzantine
         * containment, autonomous sovereign detachment, and eager POO sealing. */
  }
  part def FederationMetaGovComponent {
    attribute sourcePath  = "reasoning/evolution/federation-meta-governance.ss";
    attribute quintSpec   = "dev/proofs/quint/reasoning_evolution_federation_meta_gov_safety_spec.qnt";
    attribute leanProof   = "dev/proofs/lean/AscentFederationGovernanceCanonicalSealingAndAtomicTmpClosureSafety.lean";
    attribute frozenSlots = 10;
  }
}
