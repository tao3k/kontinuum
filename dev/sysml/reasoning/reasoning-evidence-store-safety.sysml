// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEvidenceStoreSafety {
  requirement def EvidenceStoreSafetyReq {
    doc /* Fail-closed provenance seal inputs, evidence seal validation, quarantine anti-self-endorsement, and O(1) mid-flight cone mutation checks in reasoning/evidence/store.ss. */
  }
  part def EvidenceStoreSubsystem {
    attribute sourceFile : String = "reasoning/evidence/store.ss";
    attribute leanProof : String = "dev/proofs/lean/ReasoningDomainAndFactoredOptionWaveSafety.lean";
    attribute quintSpec : String = "dev/proofs/quint/reasoning_evidence_store_safety_spec.qnt";
    attribute oracle : String = "t/conformance/reasoning-evidence-store-safety-itf-conformance.ss";
  }
}
