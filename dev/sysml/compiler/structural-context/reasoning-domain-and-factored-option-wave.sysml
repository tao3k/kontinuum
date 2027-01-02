// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningDomainAndFactoredOptionWave {
  doc /* Ceiling XXXI (M26-M28): Unifying Evidence, Lineage Abstraction, and
         Evolution Reasoning under Top-Level Reasoning DI with Thin Runtime
         Hardware Bridges, plus Shared Option-Prefix Factoring and Adaptive
         Wave Chunking on Apple Metal. */

  private import ScalarValues::*;

  part def ReasoningDomainPlane {
    doc /* Top-level Reasoning DI domain owning temporal-causality, evidence,
           lineage abstraction, and pure-Scheme evolution reasoning with zero
           direct C/FFI imports. */
    attribute reasoningCffiImports : Integer;
    attribute evidenceInReasoning : Boolean;
    attribute lineageAbstractionInReasoning : Boolean;
    attribute evolutionInReasoning : Boolean;
  }

  part def RuntimeActuationBridge {
    doc /* Runtime plane docking Reasoning.evidence, Reasoning.lineage, and
           Reasoning.evolution onto low-level Metal GDN pools, EMMU slabs,
           isolated 0-ULP Metal qualification, and .data/config hot-reload. */
    attribute runtimeDocksFromReasoning : Boolean;
    attribute hardwareImplStaysInRuntime : Boolean;
  }

  part def FactoredOptionWaveEngine {
    doc /* Decision-head scoring engine copying q-hidden before forwarding
           the shared option LCP once, skipping redundant k=0 GDN restores,
           and executing adaptive chunked forward waves (B <= 32). */
    attribute maxChunk : Integer;
    attribute qPostLcpClobbers : Integer;
    attribute redundantK0Restores : Integer;
    attribute lmHeadCalls : Integer;
    attribute hostRoundTrips : Integer;
    attribute slotLeaks : Integer;
  }

  requirement <'REQ-RDFW-1'> ReasoningEvidenceAndLineageOwnershipReq {
    doc /* Epistemic Evidence (store, provenance seals) and the Lineage
           abstraction layer (registry, replay guard, Ascent lineage oracle,
           federated lineage, long-horizon coordinators) MUST reside under
           Reasoning (Reasoning.evidence and Reasoning.lineage) with zero
           direct C/FFI imports, while low-level hardware implementations
           (gdn-lineage-pool, container-lineage-ops) remain in Runtime
           (reasoningCffiImports == 0). */
  }

  requirement <'REQ-RDFW-2'> ReasoningEvolutionAndRuntimeDockingReq {
    doc /* Pure-Scheme Evolution reasoning (engine core, declarative engine,
           Pareto, Markov, champion memory, federation governance, quorum)
           MUST reside under Reasoning.evolution, and Runtime.evolution MUST
           act strictly as a thin hardware/Metal actuation bridge docking from
           Reasoning (runtimeDocksFromReasoning == true, reasoningCffiImports == 0). */
  }

  requirement <'REQ-RDFW-3'> FactoredOptionPrefixAndSkipRestoreReq {
    doc /* Decision-head session scoring MUST GPU-copy q-hidden BEFORE
           forwarding any shared option token prefix (opt-lcp), snapshot the
           post-LCP option fork slot once, skip redundant GDN restore for
           option k == 0, and preserve exact token-sequence equivalence and
           <= 1e-3 parity against unfactored CPU evaluation
           (qPostLcpClobbers == 0, redundantK0Restores == 0, slotLeaks == 0). */
  }

  requirement <'REQ-RDFW-4'> AdaptiveWaveChunkingZeroCopyReq {
    doc /* LM-head-free hidden-state forwarding MUST execute adaptive wave
           chunks bounded by 1 <= cb <= 32 with zero full-vocabulary LM-head
           matvecs and zero host hidden-state round-trips on mounted Metal
           decision heads (lmHeadCalls == 0, hostRoundTrips == 0). */
  }
}
