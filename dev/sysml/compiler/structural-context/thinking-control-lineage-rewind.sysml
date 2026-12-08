// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ThinkingControlLineageRewind {
  doc /* Ceiling XXVIII (M13-M17): Role-Clean Thinking Control, Certified Fact
         Projection, Multi-Slot Hybrid GDN+GQA Lineage Rewind & Closed-Think
         Milestone Seal Safety. Empirically grounded on Apple M2 Pro Metal
         OpenJEV-4B Q4_0 live <think> diagnostics and mechanized on tao3k/lean-poo. */

  private import ScalarValues::*;

  part def CertifiedThinkingController {
    doc /* Decoupled thinking-budget & certified fact-projection controller
           bridging Profiles.Config, Reasoning.ascent-think, and Byte-DFA /
           OpenJEV decision_head sidecars. */
    attribute enableThinking : Boolean;
    attribute thinkingMaxTokens : Integer;
    attribute answerMaxTokens : Integer;
    attribute factProjectionMode : String;
    attribute rewindRoleBoundaryOnly : Boolean;
    attribute uncertifiedShortCircs : Integer;
    attribute netNegativeShortCircs : Integer;
    attribute roleConfusionEvents : Integer;
  }

  part def MultiSlotGdnLineagePool {
    doc /* Multi-slot refcounted generation-tagged GDN recurrent + GQA attention-state
           checkpoint pool for O(1) multi-branch surgical rewind on hybrid
           linear+full attention models (Qwen3.5 / OpenJEV-4B / Qwen4-MoE). */
    attribute slotCapacity : Integer;
    attribute activeSlotCount : Integer;
    attribute unifiedRewindFloor : Integer;
    attribute rewindsUsed : Integer;
    attribute maxRewinds : Integer;
    attribute liveSlotOverwrites : Integer;
    attribute floorRewindViolations : Integer;
    attribute gdnKvEpochMismatches : Integer;
  }

  part def ClosedThinkMilestoneGate {
    doc /* Lineage Excision & transparent Evolution gate ensuring unclosed
           truncated <think> fragments never contaminate durable milestones
           and contract rejections always surface explicit diagnostic reasons. */
    attribute sealedMilestones : Integer;
    attribute contaminatedMilestones : Integer;
    attribute opaqueRejections : Integer;
    attribute droppedRewindSignals : Integer;
    attribute weightReloads : Integer;
  }

  requirement <'REQ-TCLR-1'> CertifiedFactProjectionAndNetGainShortCircuitReq {
    doc /* Live <think> short-circuiting MUST use a certified fact-projection
           mode (dfa-constrained, decision-head-sidecar, or tool-boundary) rather
           than unconstrained free-prose regex, and MUST trigger ONLY when
           estimated remaining thinking tokens strictly exceed injection plus
           answer overhead (uncertifiedShortCircs == 0, netNegativeShortCircs == 0). */
  }

  requirement <'REQ-TCLR-2'> ChatMLRoleBoundaryRewindIsolationReq {
    doc /* Every bi-temporal external world update or surgical rewind delta MUST
           traverse an explicit ChatML role boundary (closeThink -> closeAssistant
           -> openUserOrTool -> delta -> closeUserOrTool -> openAssistant) and
           MUST NEVER inject raw external updates inside the assistantThink role
           (roleConfusionEvents == 0). */
  }

  requirement <'REQ-TCLR-3'> MultiSlotRefcountedGdnLineagePoolReq {
    doc /* Hybrid GDN+GQA recurrent checkpointing MUST use a multi-slot
           generation-tagged refcounted pool where slots with refcount > 0 are
           strictly immune from overwrite/eviction, and every restore aligns
           GDN epoch and GQA attention-state position above max(sseFlushed, committedToolPos)
           (liveSlotOverwrites == 0, floorRewindViolations == 0, gdnKvEpochMismatches == 0). */
  }

  requirement <'REQ-TCLR-4'> DecoupledThinkingBudgetAndClosedThinkSealGateReq {
    doc /* Profiles.Config MUST decouple enable-thinking?, thinking-max-tokens
           ([64, 8192]), and answer-max-tokens ([1, 2048]) without hardcoded
           chat-template <think> suppression, and Lineage Excision MUST refuse
           to seal any turn whose </think> was not closed (contaminatedMilestones == 0). */
  }

  requirement <'REQ-TCLR-5'> TransparentContractDiagnosticsAndBoundedWaveRewindReq {
    doc /* Evolution contract rejections MUST preserve explicit non-empty
           diagnostic reasons (opaqueRejections == 0), and decode scheduling
           MUST consume every pending ascent-think rewind signal within 1 wave
           while preserving pinned weights (droppedRewindSignals == 0, weightReloads == 0). */
  }
}
