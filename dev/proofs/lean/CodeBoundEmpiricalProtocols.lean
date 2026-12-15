-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Code-Bound Empirical Contract & Protocol Suite (`dev/proofs/lean/CodeBoundEmpiricalProtocols.lean`).
--
-- Zero-boilerplate real-code POO contract composition powered directly by
-- `LeanPoo.Object.CodeBoundModule`, `LeanPoo.Object.CodeContractSyntax`, and
-- machine-emitted `LiveRefutationReceipts` (verified strictly against live disk
-- digests by `leanpoo-quint --refute-suite --emit-receipts --audit-lean`).

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.CodeBoundEmpiricalProtocols

open LeanPoo.Functional.EmpiricalRefutation
open LeanPoo.Functional.ObjectContract
open LeanPoo.Object
open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Proof
open Kontinuum.LiveRefutationReceipts

/-! ## 1. Twenty-Three Live Real-Code `CodeBoundProtocol`s (Kernel-Checked `require_probes:`) -/

@[instance_reducible] def bankedGdnBaseSpec : Protocol Nat Bool where
  inv liveBytes := liveBytes ≤ 536870912
  authorized liveBytes isFree := isFree = true ∨ liveBytes = 0
  transition _ isFree nextBytes := if isFree then nextBytes = 0 else nextBytes ≤ 536870912
  step_sound _ isFree _ _ _ hTr := by
    cases isFree <;> simp at hTr <;> omega

@[instance_reducible] def conservationBaseSpec : Protocol (Nat × Nat) Bool where
  inv st := st.1 ≤ st.2
  authorized _ _ := True
  transition _ _ st' := st'.1 ≤ st'.2
  step_sound _ _ _ _ _ hTr := hTr

bind_code_protocol turnQuiescentProtocol (Nat × Nat, Bool)
  protocol: conservationBaseSpec
  entry:    turnQuiescentConfigGovernorEntry

bind_code_protocol bankedGdnQuotientProtocol (Nat, Bool)
  protocol:       bankedGdnBaseSpec
  entry:          bankedGdnPoolAndSafeQuotientEntry
  require_probes: [permutationKillProbe "canonical-quotient:sibling-order-invariance"]

bind_code_protocol branchStealProtocol (Nat × Nat, Bool)
  protocol: conservationBaseSpec
  entry:    emmuKvBranchStealTableEntry

bind_code_protocol tierDramBankProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          emmuKvTierDramBankEntry
  require_probes: [boundaryKillProbe "tier-dram-bank:unallocated-slab-fail-closed"]

bind_code_protocol tierDiskStoreProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          emmuKvTierDiskStoreEntry
  require_probes: [faultKillProbe "tier-disk-store:inplace-corrupt-self-heal"]

bind_code_protocol fabricSessionProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          emmuKvFabricSessionEntry
  require_probes: [concurrencyKillProbe "fabric-session:atomic-close-fence-barrier"]

bind_code_protocol actorDataPlaneLifecycleProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          actorDataPlaneLifecycleEntry
  require_probes: [concurrencyKillProbe "pd-slab-stage:no-closed-ct-zombie-after-purge"]

bind_code_protocol clusterRouterEppLifecycleProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          clusterRouterEppLifecycleEntry
  require_probes: [boundaryKillProbe "cluster-router-epp:owner-fifo-reinsert-and-bounded-compaction",
                   concurrencyKillProbe "cluster-router-epp:cas-exact-once-start-stop-race"]

bind_code_protocol byzantineEpistemicMeshProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          byzantineEpistemicMeshEntry
  require_probes: [boundaryKillProbe "byzantine-mesh:epoch-ceiling-saturation-and-pow2-guard",
                   concurrencyKillProbe "byzantine-mesh:concurrent-revoke-vs-crdt-join-epoch-fence"]

bind_code_protocol lockfreeTopicAndAffinityDirectoryProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          lockfreeTopicAndAffinityDirectoryEntry
  require_probes: [boundaryKillProbe "topic-directory:opaque-node-fanout-and-expert-bitmap-affinity",
                   concurrencyKillProbe "topic-directory:concurrent-affinity-put-evict-epoch-fence"]

bind_code_protocol clusterTrafficGovernanceSyncProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          clusterTrafficGovernanceSyncEntry
  require_probes: [boundaryKillProbe "cluster-traffic-governance:canary-weight-clamp-and-lossless-reclaim",
                   concurrencyKillProbe "cluster-traffic-governance:concurrent-proto-clamp-vs-admit-and-snapshot"]

bind_code_protocol epistemicDecisionCollapseProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          epistemicDecisionCollapseEntry
  require_probes: [boundaryKillProbe "epistemic-decision-collapse:pow2-guard-negative-winner-and-bit-epoch",
                   concurrencyKillProbe "epistemic-decision-collapse:concurrent-commit-fact-change-vs-lookup-fast"]

bind_code_protocol cartridgeRevocationCoherencyProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          cartridgeRevocationCoherencyEntry
  require_probes: [boundaryKillProbe "cartridge-revocation-coherency:negative-ns-reject-and-pow2-guard",
                   concurrencyKillProbe "cartridge-revocation-coherency:concurrent-revoke-vs-seed-and-lookup"]

bind_code_protocol counterfactualCausalRefutationProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          counterfactualCausalRefutationEntry
  require_probes: [boundaryKillProbe "counterfactual-causal-refutation:cost-dominance-clamp-and-censorship-defense",
                   concurrencyKillProbe "counterfactual-causal-refutation:concurrent-seqlock-safe-and-gate-stress"]

bind_code_protocol stateHandoffSyncAndSealProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          stateHandoffSyncAndSealEntry
  require_probes: [boundaryKillProbe "state-handoff:negative-tenant-aba-fifo-and-cap-shrink",
                   concurrencyKillProbe "state-handoff:concurrent-import-evict-and-telemetry-stress"]

bind_code_protocol epistemicTraceJitGossipProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          epistemicTraceJitGossipEntry
  require_probes: [boundaryKillProbe "epistemic-trace-jit:byzantine-downgrade-shield-window-and-empty-anchor",
                   faultKillProbe "epistemic-trace-jit:wire-tamper-cross-model-oversize-and-quotient-idempotence"]

bind_code_protocol prewarmEgraphAutolockProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          prewarmEgraphAutolockEntry
  require_probes: [boundaryKillProbe "prewarm-egraph-autolock:occupancy-overflow-sram-ceiling-and-dedup",
                   faultKillProbe "prewarm-egraph-autolock:zero-ulp-rewrite-rejection-and-hardware-envelope"]

bind_code_protocol geometricWaveHorizonProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          geometricWaveHorizonEntry
  require_probes: [boundaryKillProbe "geometric-wave-horizon:boundary-occupancy-and-governor-math",
                   concurrencyKillProbe "geometric-wave-horizon:concurrent-prewarm-stats-and-shape-memo-poisoning"]

bind_code_protocol directReplyQuorumAndFenceProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          directReplyQuorumAndFenceEntry
  require_probes: [boundaryKillProbe "direct-reply-quorum-and-fence:oob-overflow-and-monotone-quorum",
                   concurrencyKillProbe "direct-reply-quorum-and-fence:concurrent-race-calm-and-fence-stress"]

bind_code_protocol microStreamBrokerProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          microStreamBrokerEntry
  require_probes: [boundaryKillProbe "micro-stream-broker:fair-alternation-and-atomic-receipt-fail-closed",
                   concurrencyKillProbe "micro-stream-broker:concurrent-dekker-wake-piggyback-and-nonneg-pending"]

bind_code_protocol lineagePoolCoherencyProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          lineagePoolCoherencyEntry
  require_probes: [boundaryKillProbe "lineage-pool-coherency:transitive-quarantine-evict-and-session-cleanup",
                   concurrencyKillProbe "lineage-pool-coherency:concurrent-seqlock-append-and-transitive-quarantine"]

bind_code_protocol reasoningEpistemicSyncProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          reasoningEpistemicSyncEntry
  require_probes: [boundaryKillProbe "reasoning-epistemic-sync:fail-closed-gates-and-peer-reserve",
                   concurrencyKillProbe "reasoning-epistemic-sync:concurrent-daemon-drain-and-wave-meter"]

bind_code_protocol lazyOverclockGovernanceProtocol (Nat × Nat, Bool)
  protocol:       conservationBaseSpec
  entry:          lazyOverclockGovernanceEntry
  require_probes: [boundaryKillProbe "lazy-overclock-governance:pinned-slab-floor-warm-export-and-overflow-guard",
                   concurrencyKillProbe "lazy-overclock-governance:concurrent-pin-shed-drain-and-destroy-freeze"]

/-! ## 2. One-Shot C4 CLOS-MOP Contract Suite Across All Twenty-Three Live Subsystems -/

def_code_contract_suite kontinuumRuntimeContracts
  entries:  allLiveEntries
  admitted: all_live_entries_admitted

/-! ## 3. Direct Re-Exports of `LeanPoo` Kernel Drift & Patch-Invalidation Laws -/

theorem runtime_contract_rejects_digest_drift (entry : CodeBoundEntry)
    (hDrift : entry.receipt.targetDigest ≠ entry.digest) :
    diagnose CodeBoundEntry.standardContract entry [] ≠ [] :=
  CodeBoundEntry.rejects_digest_drift entry hDrift

theorem runtime_digest_patch_invalidates_slot_obligation
    {plan : Plan CodeBoundEntry.CodeSlotKey CodeBoundEntry.CodeSlotVal}
    (cert : CertifiedObject CodeBoundEntry.CodeSlotKey CodeBoundEntry.CodeSlotVal plan)
    (patch : Patch CodeBoundEntry.CodeSlotKey (fun k => Option (CodeBoundEntry.CodeSlotVal k)))
    (hOwned : CodeBoundEntry.standardCodeSlotObligation ∈ cert.obligations)
    (hTouched : CodeBoundEntry.CodeSlotKey.digest ∈ patch.touched) :
    CodeBoundEntry.standardCodeSlotObligation ∈
      pending (proofObjectOfInstance cert.instanceValue cert.obligations) patch :=
  CodeBoundEntry.digest_patch_invalidates_slot cert patch hOwned hTouched

end Kontinuum.CodeBoundEmpiricalProtocols
