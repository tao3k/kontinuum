// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package MetalDecisionHeadClosedLoopEvolution {
  doc /* Ceiling XXIX (M18-M21): Zero-Copy Metal UMA Decision-Head Parity,
         Post-Close </think> De-Echo Hygiene, Policy-Gated Decision-Head
         Authority, and Closed-Loop Multi-Turn Collapse + Single-Model Pareto
         Evolution Safety. */

  private import ScalarValues::*;

  part def MetalDecisionHead {
    doc /* Pure-Scheme + inline-MSL zero-new-FFI Metal UMA accelerator for
           OpenJEV-4B decision_head.safetensors under Reasoning.temporal-causality,
           using sharedResident (kind=0) reset-immune weight buffers and single-tape
           command submission with automatic CPU fallback. */
    attribute mounted : Boolean;
    attribute weightBufKind : Integer;
    attribute scratchBufKind : Integer;
    attribute maxOptions : Integer;
    attribute weightResetClobbers : Integer;
    attribute parityArgmaxFlips : Integer;
    attribute unboundedScratchLeaks : Integer;
  }

  part def PostCloseDeEchoFilter {
    doc /* Answer-boundary stream filter ensuring that once </think> closes
           (via natural close, certified decision_head collapse, or thinking-max-tokens
           budget), any duplicate echoed </think> tag is suppressed cleanly. */
    attribute streamPhase : String;
    attribute duplicateCloseTagLeaks : Integer;
    attribute echoTagsSuppressed : Integer;
  }

  part def DecisionHeadPolicyAndParetoGovernor {
    doc /* Model-bundled decision_head discovery and .data/config single-model
           Pareto Evolution governor enforcing zero weight reloads on policy patches,
           host jitter <= 15%, and M7 drift bounds. */
    attribute factProjectionMode : String;
    attribute unauthorizedHeadExec : Integer;
    attribute headWeightReloads : Integer;
    attribute paretoJitterViolations : Integer;
    attribute unverifiedPromotions : Integer;
  }

  requirement <'REQ-MDHE-1'> MetalDecisionHeadResetImmunityAndParityReq {
    doc /* Mounted Metal UMA decision_head weights MUST reside in sharedResident
           (kind=0) buffers immune from gpu-prog-reset!, execute in a single blind
           command tape with bounded scratch (K <= maxOptions, CPU fallback otherwise),
           and preserve exact argmax parity and permutation equivariance against the
           pure-Scheme reference (weightResetClobbers == 0, parityArgmaxFlips == 0,
           unboundedScratchLeaks == 0). */
  }

  requirement <'REQ-MDHE-2'> PostCloseThinkDeEchoHygieneReq {
    doc /* Once </think> transitions the assistant stream out of thinking phase
           (naturally, via decision_head collapse, or via forced thinking-max-tokens
           budget closure), any echoed </think> token MUST be suppressed cleanly
           before streaming or milestone sealing (duplicateCloseTagLeaks == 0). */
  }

  requirement <'REQ-MDHE-3'> DecisionHeadPolicyAuthorityAndZeroReloadReq {
    doc /* Optional discovery of model-bundled decision_head.safetensors MUST gate
           non-autoregressive collapse strictly on hot-reloaded Profiles.Config
           fact-projection-mode and confidence threshold while preserving pinned
           backbone and decision_head Metal UMA handles across hot config patches
           (unauthorizedHeadExec == 0, headWeightReloads == 0). */
  }

  requirement <'REQ-MDHE-4'> CompositionalMultiTurnCollapseAndParetoSafetyReq {
    doc /* Composing Lineage Excision, Metal decision_head non-autoregressive
           <think> collapse, and M15 multi-slot GDN rewind MUST maintain valid
           decoupled budgets while single-model .data/config Pareto Evolution
           promotes ONLY candidates satisfying host jitter <= 15% and M7 quality
           bounds (paretoJitterViolations == 0, unverifiedPromotions == 0). */
  }
}
