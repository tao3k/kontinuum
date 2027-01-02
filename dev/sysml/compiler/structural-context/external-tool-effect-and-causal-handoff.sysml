// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ExternalToolEffectAndCausalHandoff {
  doc /* Ceilings XXV-XXVI & Joint Cross-Plane Defect M18: Idempotent External
         Tool-Effect Compensation Ledger (M10), Multi-Agent Causal-Contract
         Handoff Firewall (M11), and Coupled GDN Rewind Floor & Closed-Think
         Handoff Safety (M10 x M11 x M15 x M16 x M18). */

  private import ScalarValues::*;

  part def IdempotentToolEffectLedger {
    doc /* Immortal flat still-slab external tool-effect outbox separating
           speculative dry-run staging, live committed compensable vs
           irreversible tools, and exact once-only inverse compensation. */
    attribute ledgerEpoch : Integer;
    attribute irreversibleFloorPos : Integer;
    attribute doubleExecutions : Integer;
    attribute orphanedBranchEffects : Integer;
    attribute uncompensatedRewindBreaches : Integer;
    attribute blockedReplays : Integer;
    attribute blockedFloorBreaches : Integer;
  }

  part def CausalContractHandoffFirewall {
    doc /* Constant-size O(1) typed causal-contract envelope firewall between
           heterogeneous specialist agents (e.g. OpenJEV planner -> Qwen coder),
           enforcing world-epoch equality, zero dirty-cone overlap, closed-think
           M16 closure, and live-committed tool subset checks. */
    attribute maxEnvelopeSlots : Integer;
    attribute worldEpoch : Integer;
    attribute peakPayloadSlots : Integer;
    attribute staleHandoffs : Integer;
    attribute crossAgentPhantoms : Integer;
    attribute ghostToolHandoffs : Integer;
    attribute rejectedHandoffs : Integer;
  }

  part def JointToolHandoffRewindGovernor {
    doc /* 8-plane runtime governor coupling IdempotentToolEffectLedger,
           CausalContractHandoffFirewall, MultiSlotGdnLineagePool, and
           world-drift surgical invalidation. */
    part ledger : IdempotentToolEffectLedger;
    part handoff : CausalContractHandoffFirewall;
  }

  requirement <'REQ-TECH-1'> DryRunSpeculativeToolStagingAndIdempotentOutboxReq {
    doc /* Speculative branches MUST stage external tool mutations exclusively in
           a volatile dry-run journal until verified M8 winner commit matching
           ledgerEpoch, and crash-resume retries MUST deduplicate against
           committedMask | compensatedMask (doubleExecutions == 0,
           orphanedBranchEffects == 0). */
  }

  requirement <'REQ-TECH-2'> ExactInverseCompensationAndDisjointOutboxReq {
    doc /* Rewinding live compensable tool effects MUST atomically move targeted
           bits from committedMask to compensatedMask while bumping ledgerEpoch
           so (committedMask & compensatedMask) == 0 holds across arbitrary traces
           and compensated effects can never be replayed. */
  }

  requirement <'REQ-TECH-3'> ConstantSizeEpochAndDirtyConeHandoffFirewallReq {
    doc /* Cross-agent handoffs MUST use typed O(1) causal-contract envelopes
           with payloadSlots <= maxEnvelopeSlots, env.verified == true,
           env.worldEpoch == receiver.worldEpoch, and (env.factMask & dirtyMask) == 0
           (staleHandoffs == 0, crossAgentPhantoms == 0). */
  }

  requirement <'REQ-TECH-4'> ZeroGhostOrCompensatedToolAndClosedThinkHandoffReq {
    doc /* Every admitted cross-agent handoff envelope MUST satisfy
           env.thinkClosed == true (M16), (env.toolEffectMask & compensatedMask) == 0,
           and env.toolEffectMask subseteq committedMask so uncommitted speculative
           or compensated tools never leak across agents (ghostToolHandoffs == 0). */
  }

  requirement <'REQ-TECH-5'> IrreversibleToolFloorAndCompensableGdnRewindReq {
    doc /* Hybrid GDN+Lineage surgical rewind MUST fail closed whenever
           targetPos < max(sseFlushedPos, irreversibleFloorPos) or rewindMask
           intersects irreversibleMask, and MUST atomically compensate any
           targeted compensable tools before restoring recurrent state
           (uncompensatedRewindBreaches == 0). */
  }
}
