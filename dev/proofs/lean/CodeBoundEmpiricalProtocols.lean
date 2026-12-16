-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Code-Bound Empirical Contract & Protocol Suite (`dev/proofs/lean/CodeBoundEmpiricalProtocols.lean`).
--
-- Zero-boilerplate real-code POO contract & protocol composition powered by
-- `LeanPoo.Object.CodeContractSyntax` (`def_code_protocol_suite`,
-- `def_code_contract_suite`) and machine-emitted `LiveRefutationReceipts`
-- (verified strictly against live disk digests by `leanpoo-verify`).

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.CodeBoundEmpiricalProtocols

open LeanPoo.Functional.EmpiricalRefutation
open LeanPoo.Functional.ObjectContract
open LeanPoo.Object
open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Proof
open Kontinuum.LiveRefutationReceipts

/-! ## 1. Thirty Live Real-Code `CodeBoundProtocol`s (Kernel-Checked `require_probes:`) -/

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

bind_code_protocol bankedGdnQuotientProtocol (Nat, Bool)
  protocol:       bankedGdnBaseSpec
  entry:          bankedGdnPoolAndSafeQuotientEntry
  require_probes: [permutationKillProbe "canonical-quotient:sibling-order-invariance",
                   goalAttackProbe "banked-gdn-pool-and-safe-quotient:goal:quotient-idempotent-closure-law",
                   algebraicLawRefuteProbe "banked-gdn-pool-and-safe-quotient:attack:quotient-non-idempotent-optimization"]

def_code_protocol_suite (Nat × Nat, Bool)
  default_protocol: conservationBaseSpec {
  bind: turnQuiescentProtocol          entry: turnQuiescentConfigGovernorEntry
  bind: branchStealProtocol            entry: emmuKvBranchStealTableEntry
  bind: tierDramBankProtocol           entry: emmuKvTierDramBankEntry
    require_probes: [boundaryKillProbe "tier-dram-bank:unallocated-slab-fail-closed"]
  bind: tierDiskStoreProtocol          entry: emmuKvTierDiskStoreEntry
    require_probes: [faultKillProbe "tier-disk-store:inplace-corrupt-self-heal"]
  bind: fabricSessionProtocol          entry: emmuKvFabricSessionEntry
    require_probes: [concurrencyKillProbe "fabric-session:atomic-close-fence-barrier"]
  bind: actorDataPlaneLifecycleProtocol entry: actorDataPlaneLifecycleEntry
    require_probes: [concurrencyKillProbe "pd-slab-stage:no-closed-ct-zombie-after-purge"]
  bind: clusterRouterEppLifecycleProtocol entry: clusterRouterEppLifecycleEntry
    require_probes: [boundaryKillProbe "cluster-router-epp:owner-fifo-reinsert-and-bounded-compaction",
                     concurrencyKillProbe "cluster-router-epp:cas-exact-once-start-stop-race"]
  bind: byzantineEpistemicMeshProtocol entry: byzantineEpistemicMeshEntry
    require_probes: [boundaryKillProbe "byzantine-mesh:epoch-ceiling-saturation-and-pow2-guard",
                     concurrencyKillProbe "byzantine-mesh:concurrent-revoke-vs-crdt-join-epoch-fence"]
  bind: lockfreeTopicAndAffinityDirectoryProtocol entry: lockfreeTopicAndAffinityDirectoryEntry
    require_probes: [boundaryKillProbe "topic-directory:opaque-node-fanout-and-expert-bitmap-affinity",
                     concurrencyKillProbe "topic-directory:concurrent-affinity-put-evict-epoch-fence"]
  bind: clusterTrafficGovernanceSyncProtocol entry: clusterTrafficGovernanceSyncEntry
    require_probes: [boundaryKillProbe "cluster-traffic-governance:canary-weight-clamp-and-lossless-reclaim",
                     concurrencyKillProbe "cluster-traffic-governance:concurrent-proto-clamp-vs-admit-and-snapshot",
                     goalAttackProbe "cluster-traffic-governance-sync:goal:overflow-and-shed-corner",
                     goalAttackProbe "cluster-traffic-governance-sync:goal:lossless-bounded-fifo-safety"]
  bind: epistemicDecisionCollapseProtocol entry: epistemicDecisionCollapseEntry
    require_probes: [boundaryKillProbe "epistemic-decision-collapse:pow2-guard-negative-winner-and-bit-epoch",
                     concurrencyKillProbe "epistemic-decision-collapse:concurrent-commit-fact-change-vs-lookup-fast"]
  bind: cartridgeRevocationCoherencyProtocol entry: cartridgeRevocationCoherencyEntry
    require_probes: [boundaryKillProbe "cartridge-revocation-coherency:negative-ns-reject-and-pow2-guard",
                     concurrencyKillProbe "cartridge-revocation-coherency:concurrent-revoke-vs-seed-and-lookup",
                     goalAttackProbe "cartridge-revocation-coherency:goal:foreign-revocation-corner",
                     goalAttackProbe "cartridge-revocation-coherency:goal:zero-stale-serve-and-launder"]
  bind: counterfactualCausalRefutationProtocol entry: counterfactualCausalRefutationEntry
    require_probes: [boundaryKillProbe "counterfactual-causal-refutation:cost-dominance-clamp-and-censorship-defense",
                     concurrencyKillProbe "counterfactual-causal-refutation:concurrent-seqlock-safe-and-gate-stress"]
  bind: stateHandoffSyncAndSealProtocol entry: stateHandoffSyncAndSealEntry
    require_probes: [boundaryKillProbe "state-handoff:negative-tenant-aba-fifo-and-cap-shrink",
                     concurrencyKillProbe "state-handoff:concurrent-import-evict-and-telemetry-stress",
                     goalAttackProbe "state-handoff-sync-and-seal:goal:tamper-or-tenant-conflict-corner",
                     goalAttackProbe "state-handoff-sync-and-seal:goal:zero-cross-tenant-or-unsafe-accept"]
  bind: epistemicTraceJitGossipProtocol entry: epistemicTraceJitGossipEntry
    require_probes: [boundaryKillProbe "epistemic-trace-jit:byzantine-downgrade-shield-window-and-empty-anchor",
                     faultKillProbe "epistemic-trace-jit:wire-tamper-cross-model-oversize-and-quotient-idempotence",
                     goalAttackProbe "epistemic-trace-jit-gossip:goal:super32-annihilation-corner",
                     goalAttackProbe "epistemic-trace-jit-gossip:goal:zero-poison-or-sram-overflow"]
  bind: prewarmEgraphAutolockProtocol  entry: prewarmEgraphAutolockEntry
    require_probes: [boundaryKillProbe "prewarm-egraph-autolock:occupancy-overflow-sram-ceiling-and-dedup",
                     faultKillProbe "prewarm-egraph-autolock:zero-ulp-rewrite-rejection-and-hardware-envelope",
                     optimizationRefuteProbe "prewarm-egraph-autolock:attack:egraph-rewrite-non-zero-ulp-fastpath"]
  bind: geometricWaveHorizonProtocol   entry: geometricWaveHorizonEntry
    require_probes: [boundaryKillProbe "geometric-wave-horizon:boundary-occupancy-and-governor-math",
                     concurrencyKillProbe "geometric-wave-horizon:concurrent-prewarm-stats-and-shape-memo-poisoning"]
  bind: directReplyQuorumAndFenceProtocol entry: directReplyQuorumAndFenceEntry
    require_probes: [boundaryKillProbe "direct-reply-quorum-and-fence:oob-overflow-and-monotone-quorum",
                     concurrencyKillProbe "direct-reply-quorum-and-fence:concurrent-race-calm-and-fence-stress"]
  bind: microStreamBrokerProtocol      entry: microStreamBrokerEntry
    require_probes: [boundaryKillProbe "micro-stream-broker:fair-alternation-and-atomic-receipt-fail-closed",
                     concurrencyKillProbe "micro-stream-broker:concurrent-dekker-wake-piggyback-and-nonneg-pending"]
  bind: lineagePoolCoherencyProtocol   entry: lineagePoolCoherencyEntry
    require_probes: [boundaryKillProbe "lineage-pool-coherency:transitive-quarantine-evict-and-session-cleanup",
                     concurrencyKillProbe "lineage-pool-coherency:concurrent-seqlock-append-and-transitive-quarantine"]
  bind: reasoningEpistemicSyncProtocol entry: reasoningEpistemicSyncEntry
    require_probes: [boundaryKillProbe "reasoning-epistemic-sync:fail-closed-gates-and-peer-reserve",
                     concurrencyKillProbe "reasoning-epistemic-sync:concurrent-daemon-drain-and-wave-meter"]
  bind: lazyOverclockGovernanceProtocol entry: lazyOverclockGovernanceEntry
    require_probes: [boundaryKillProbe "lazy-overclock-governance:pinned-slab-floor-warm-export-and-overflow-guard",
                     concurrencyKillProbe "lazy-overclock-governance:concurrent-pin-shed-drain-and-destroy-freeze"]
  bind: actorDirectForwardDispatchProtocol entry: actorDirectForwardDispatchEntry
    require_probes: [boundaryKillProbe "actor-direct-forward-dispatch:adaptive-sizing-drain-before-stop-and-seqno-cas",
                     concurrencyKillProbe "actor-direct-forward-dispatch:concurrent-admit-vs-drain-close-and-dup-cas-storm",
                     goalAttackProbe "actor-direct-forward-dispatch:goal:close-under-flight-corner",
                     goalAttackProbe "actor-direct-forward-dispatch:goal:zero-thread-conservation-safety"]
  bind: adaptiveSupervisedActorProtocol entry: adaptiveSupervisedActorEntry
    require_probes: [boundaryKillProbe "adaptive-supervised-actor:sizing-antitonicity-restart-escalation-and-burst-actor",
                     concurrencyKillProbe "adaptive-supervised-actor:concurrent-cas-rescale-monotonic-gen-and-credit-conservation"]
  bind: emmuSeqlockDirectoryAtomicHydrateProtocol entry: emmuSeqlockDirectoryAtomicHydrateEntry
    require_probes: [boundaryKillProbe "emmu-seqlock-directory:knuth-backward-shift-exact-once-grad-and-boot-barrier",
                     concurrencyKillProbe "emmu-seqlock-directory:concurrent-seqlock-readers-vs-install-revoke-and-hydrate",
                     goalAttackProbe "emmu-seqlock-directory-atomic-hydrate:goal:dense-probe-backward-shift-corner",
                     goalAttackProbe "emmu-seqlock-directory-atomic-hydrate:goal:zero-torn-read-and-double-grad"]
  bind: meshResidencyGovernorProtocol   entry: meshResidencyGovernorEntry
    require_probes: [boundaryKillProbe "mesh-residency-governor:antitone-branch-lease-open-and-clamp-bounds",
                     concurrencyKillProbe "mesh-residency-governor:concurrent-eager-poo-telemetry-and-reset",
                     goalAttackProbe "mesh-residency-governor:goal:open-breaker-max-pressure",
                     goalAttackProbe "mesh-residency-governor:goal:no-open-steal-or-leak",
                     backwardRefuteProbe "mesh-residency-governor:attack:buggy-open-lease-inversion"]
  bind: meshGatewaySyncLifecycleProtocol entry: meshGatewaySyncLifecycleEntry
    require_probes: [boundaryKillProbe "mesh-gateway-sync-lifecycle:codec-validation-dynamic-config-sync-and-unwind",
                     concurrencyKillProbe "mesh-gateway-sync-lifecycle:concurrent-cas-lifecycle-conns-and-stats-storm"]
  bind: sliceResidencyGovernorProtocol  entry: sliceResidencyGovernorEntry
    require_probes: [boundaryKillProbe "slice-residency-governor:footprint-guard-mode-lattice-and-caps",
                     concurrencyKillProbe "slice-residency-governor:concurrent-telemetry-and-horizon-probe-swap",
                     goalAttackProbe "slice-residency-governor:goal:open-breaker-reclaim-corner",
                     goalAttackProbe "slice-residency-governor:goal:zero-post-trip-exec-and-0ulp",
                     backwardRefuteProbe "slice-residency-governor:attack:buggy-open-sram-leak"]
  bind: dispatchResidencyGovernorProtocol entry: dispatchResidencyGovernorEntry
    require_probes: [boundaryKillProbe "dispatch-residency-governor:mode-lattice-antitone-caps-and-ttl-clamp",
                     concurrencyKillProbe "dispatch-residency-governor:concurrent-eager-poo-telemetry-and-policy-derive",
                     goalAttackProbe "dispatch-residency-governor:goal:open-breaker-tape-cap-clamp",
                     goalAttackProbe "dispatch-residency-governor:goal:zero-hydrate-orphan-or-leak",
                     backwardRefuteProbe "dispatch-residency-governor:attack:buggy-open-replay"]
  bind: graphDiffMorphismProtocol       entry: graphDiffMorphismEntry
    require_probes: [conformanceProbe "graph-diff-morphism:quint-loader-check",
                     goalAttackProbe "graph-diff-morphism:goal:committed-morphism-corner",
                     goalAttackProbe "graph-diff-morphism:goal:graph-morphism-safety",
                     algebraicLawRefuteProbe "graph-diff-morphism:attack:graph-diff-overlapping-write-conflict"]
  bind: epistemicSiliconSynthesisProtocol entry: epistemicSiliconSynthesisEntry
    require_probes: [conformanceProbe "epistemic-silicon-synthesis:quint-loader-check",
                     goalAttackProbe "epistemic-silicon-synthesis:goal:unsafe-kernel-rejection-corner",
                     goalAttackProbe "epistemic-silicon-synthesis:goal:zero-memory-or-semantic-hazard"]
  bind: semanticResidualTransportProtocol entry: semanticResidualTransportEntry
    require_probes: [conformanceProbe "semantic-residual-transport:quint-loader-check",
                     goalAttackProbe "semantic-residual-transport:goal:residual-transport-safety"]
  bind: marginCertifiedDepthExitProtocol  entry: marginCertifiedDepthExitEntry
    require_probes: [conformanceProbe "margin-certified-depth-exit:quint-loader-check",
                     goalAttackProbe "margin-certified-depth-exit:goal:early-exit-savings-corner",
                     goalAttackProbe "margin-certified-depth-exit:goal:zero-argmax-flip-safety",
                     optimizationRefuteProbe "margin-certified-depth-exit:attack:mcde-naive-uncertified-early-exit"]
  bind: lowmemEnergyStillSlabProtocol     entry: lowmemEnergyStillSlabEntry
    require_probes: [conformanceProbe "lowmem-energy-still-slab:quint-loader-check",
                     goalAttackProbe "lowmem-energy-still-slab:goal:lowmem-closure-safety",
                     theoreticalBoundRefuteProbe "lowmem-energy-still-slab:attack:asymmetric-silicon-naive-cube-energy-dominance"]
  bind: selfEvolvingVerifierProtocol      entry: selfEvolvingVerifierEntry
    require_probes: [conformanceProbe "self-evolving-verifier:quint-loader-check",
                     goalAttackProbe "self-evolving-verifier:goal:reward-hack-blocked-corner",
                     goalAttackProbe "self-evolving-verifier:goal:root-tcb-godel-safety"]
  bind: stdLeaseLedgerProtocol            entry: stdLeaseLedgerEntry
    require_probes: [conformanceProbe "std-lease-ledger:quint-loader-check",
                     goalAttackProbe "std-lease-ledger:goal:double-release-blocked-corner",
                     goalAttackProbe "std-lease-ledger:goal:lease-conservation-master-safety"]
  bind: reversibleEpistemicContinuationProtocol entry: reversibleEpistemicContinuationEntry
    require_probes: [conformanceProbe "reversible-epistemic-continuation:quint-loader-check",
                     goalAttackProbe "reversible-epistemic-continuation:goal:cone-rewind-corner",
                     goalAttackProbe "reversible-epistemic-continuation:goal:reversible-continuation-safety",
                     theoreticalBoundRefuteProbe "reversible-epistemic-continuation:attack:reversible-cone-rewind-vs-full-recompute-cost"]
  bind: concurrencyPoolActorTeardownProtocol entry: concurrencyPoolActorTeardownEntry
    require_probes: [conformanceProbe "concurrency-pool-actor-teardown:quint-loader-check",
                     goalAttackProbe "concurrency-pool-actor-teardown:goal:closed-handle-and-fiber-rollback-corner",
                     goalAttackProbe "concurrency-pool-actor-teardown:goal:teardown-atomic-state-safety"]
  bind: chatTurnPrefixAndWorkerLifecycleProtocol entry: chatTurnPrefixAndWorkerLifecycleEntry
    require_probes: [boundaryKillProbe "chat-turn-prefix-and-worker-lifecycle:longest-prefix-cli-bounds-and-prefetch-floor",
                     concurrencyKillProbe "chat-turn-prefix-and-worker-lifecycle:concurrent-parent-pipe-eof-zero-orphan-completion",
                     goalAttackProbe "chat-turn-prefix-and-worker-lifecycle:goal:reach-long-turn-live-hit",
                     goalAttackProbe "chat-turn-prefix-and-worker-lifecycle:goal:reach-zero-orphan-and-help",
                     goalAttackProbe "chat-turn-prefix-and-worker-lifecycle:goal:refute-lifecycle-invariants"]
  bind: pinSafeDeferredRetireCacheProtocol entry: pinSafeDeferredRetireCacheEntry
    require_probes: [conformanceProbe "pin-safe-deferred-retire-cache:quint-loader-check",
                     goalAttackProbe "pin-safe-deferred-retire-cache:goal:deferred-retire-pin-corner",
                     goalAttackProbe "pin-safe-deferred-retire-cache:goal:pin-safe-conservation-safety"]
  bind: unifiedDecisionPackstoreEscalationProtocol entry: unifiedDecisionPackstoreEscalationEntry
    require_probes: [conformanceProbe "unified-decision-packstore-escalation:quint-loader-check",
                     goalAttackProbe "unified-decision-packstore-escalation:goal:cold-start-hydrate-corner",
                     goalAttackProbe "unified-decision-packstore-escalation:goal:cross-plane-packstore-safety"]
  bind: fiberContinuationActorExecutorProtocol entry: fiberContinuationActorExecutorEntry
    require_probes: [conformanceProbe "fiber-continuation-actor-executor:quint-loader-check",
                     goalAttackProbe "fiber-continuation-actor-executor:goal:hot-fiber-preemption-corner",
                     goalAttackProbe "fiber-continuation-actor-executor:goal:fiber-actor-isolation-safety"]
  bind: bitemporalCausalIrAdversarialProtocol entry: bitemporalCausalIrAdversarialEntry
    require_probes: [conformanceProbe "bitemporal-causal-ir-adversarial:quint-loader-check",
                     goalAttackProbe "bitemporal-causal-ir-adversarial:goal:hostile-neuro-or-spoof-corner",
                     goalAttackProbe "bitemporal-causal-ir-adversarial:goal:bitemporal-causal-ir-master-safety"]
  bind: stdSyncChannelConvergenceProtocol entry: stdSyncChannelConvergenceEntry
    require_probes: [conformanceProbe "std-sync-channel-convergence:quint-loader-check",
                     goalAttackProbe "std-sync-channel-convergence:goal:bundle-publish-and-worker-drain-corner",
                     goalAttackProbe "std-sync-channel-convergence:goal:zero-deadlock-alias-or-torn-read-safety"]
  bind: coldBootAndMmapPrefillProtocol entry: coldBootAndMmapPrefillEntry
    require_probes: [boundaryKillProbe "cold-boot-and-mmap-prefill:chunk-lazy-cache-and-turn1-pack-bounds",
                     concurrencyKillProbe "cold-boot-and-mmap-prefill:concurrent-active-turn-preempts-prefetch",
                     goalAttackProbe "cold-boot-and-mmap-prefill:goal:reach-safe-large-mmap-and-cache-lifecycle",
                     goalAttackProbe "cold-boot-and-mmap-prefill:goal:reach-warm-pack-and-active-turn-yield",
                     goalAttackProbe "cold-boot-and-mmap-prefill:goal:refute-cold-boot-and-mmap-safety",
                     backwardRefuteProbe "cold-boot-and-mmap-prefill:attack:monolithic-no-readahead-storm",
                     backwardRefuteProbe "cold-boot-and-mmap-prefill:attack:eager-base-msl-compile",
                     backwardRefuteProbe "cold-boot-and-mmap-prefill:attack:corrupt-artifact-cache",
                     backwardRefuteProbe "cold-boot-and-mmap-prefill:attack:turn1-sync-pack-and-bg-contention",
                     backwardReachProbe "cold-boot-and-mmap-prefill:attack:defensive-cold-boot-recovery"]
  bind: protoAscentTcDynamicDslProtocol   entry: protoAscentTcDynamicDslEntry
    require_probes: [conformanceProbe "proto-ascent-tc-dynamic-dsl:quint-loader-check",
                     goalAttackProbe "proto-ascent-tc-dynamic-dsl:goal:proto-ascent-master-invariants",
                     optimizationRefuteProbe "proto-ascent-tc-dynamic-dsl:attack:proto-ascent-bloom-and-self-endorsement"]
  bind: stdEpistemicFrontierProtocol      entry: stdEpistemicFrontierEntry
    require_probes: [conformanceProbe "std-epistemic-frontier:quint-loader-check",
                     goalAttackProbe "std-epistemic-frontier:goal:frontier-depth-exit-vsync-master-invariants",
                     optimizationRefuteProbe "std-epistemic-frontier:attack:depth-exit-margin-tightness"]
  bind: ascentMonotonicLongHorizonFixpointProtocol entry: ascentMonotonicLongHorizonFixpointEntry
    require_probes: [conformanceProbe "ascent-monotonic-long-horizon-fixpoint:quint-loader-check",
                     goalAttackProbe "ascent-monotonic-long-horizon-fixpoint:goal:ascent-monotonic-master-invariants",
                     optimizationRefuteProbe "ascent-monotonic-long-horizon-fixpoint:attack:ascent-stale-epoch-and-stratum-regression"]
  bind: hierarchicalLongHorizonResumeProtocol entry: hierarchicalLongHorizonResumeEntry
    require_probes: [conformanceProbe "hierarchical-long-horizon-resume:quint-loader-check",
                     goalAttackProbe "hierarchical-long-horizon-resume:goal:hierarchical-resume-master-invariants",
                     theoreticalBoundRefuteProbe "hierarchical-long-horizon-resume:attack:hierarchical-ring-flat-memory-domination"]
  bind: crossRepoProofCarryingCartridgeProtocol entry: crossRepoProofCarryingCartridgeEntry
    require_probes: [conformanceProbe "cross-repo-proof-carrying-cartridge:quint-loader-check",
                     goalAttackProbe "cross-repo-proof-carrying-cartridge:goal:cross-repo-cartridge-master-invariants",
                     algebraicLawRefuteProbe "cross-repo-proof-carrying-cartridge:attack:cartridge-skip-probation-fastpath"]
  bind: breakerBirthAndSseFramingProtocol entry: breakerBirthAndSseFramingEntry
    require_probes: [boundaryKillProbe "breaker-birth-and-sse-framing:birth-burn-crisis-sse-framing-and-aot-bounds",
                     concurrencyKillProbe "breaker-birth-and-sse-framing:concurrent-policy-invariance",
                     goalAttackProbe "breaker-birth-and-sse-framing:goal:reach-healthy-birth-crisis-reject-and-rt118-trip",
                     goalAttackProbe "breaker-birth-and-sse-framing:goal:reach-open-refresh-sse-500-and-stale-aot",
                     goalAttackProbe "breaker-birth-and-sse-framing:goal:refute-breaker-birth-and-sse-safety",
                     backwardRefuteProbe "breaker-birth-and-sse-framing:attack:prebirth-burn-false-trip",
                     backwardRefuteProbe "breaker-birth-and-sse-framing:attack:open-breaker-stale-wedge",
                     backwardRefuteProbe "breaker-birth-and-sse-framing:attack:premature-200-on-prefill-error",
                     backwardRefuteProbe "breaker-birth-and-sse-framing:attack:genuine-low-ram-or-swap-at-birth",
                     backwardReachProbe "breaker-birth-and-sse-framing:attack:defensive-healthy-cold-boot-sse-stream"]
  bind: seqlockConsistentAbPackstoreAtomicHydrateProtocol entry: seqlockConsistentAbPackstoreAtomicHydrateEntry
    require_probes: [conformanceProbe "seqlock-consistent-ab-packstore-atomic-hydrate:quint-loader-check",
                     goalAttackProbe "seqlock-consistent-ab-packstore-atomic-hydrate:goal:ab-sidecar-fallback-corner",
                     goalAttackProbe "seqlock-consistent-ab-packstore-atomic-hydrate:goal:seqlock-ab-packstore-safety",
                     optimizationRefuteProbe "seqlock-consistent-ab-packstore-atomic-hydrate:attack:seqlock-ab-naive-fallback"]
  bind: singleNodeLowmemEnergyEngineProtocol entry: singleNodeLowmemEnergyEngineEntry
    require_probes: [conformanceProbe "single-node-lowmem-energy-engine:quint-loader-check",
                     goalAttackProbe "single-node-lowmem-energy-engine:goal:asymmetric-cube-vector-routing-corner",
                     goalAttackProbe "single-node-lowmem-energy-engine:goal:asymmetric-silicon-energy-safety",
                     theoreticalBoundRefuteProbe "single-node-lowmem-energy-engine:attack:asymmetric-silicon-naive-cube-energy-dominance"]
  bind: globalPooSlotAtomicCellProtocol entry: globalPooSlotAtomicCellEntry
    require_probes: [boundaryKillProbe "global-poo-slot-atomic-cell:governor-refcount-seq-gate-and-poo-slots",
                     concurrencyKillProbe "global-poo-slot-atomic-cell:concurrent-fd-swap-policy-and-drain-storm",
                     goalAttackProbe "global-poo-slot-atomic-cell:goal:drain-reject-and-dup-fd-corner",
                     goalAttackProbe "global-poo-slot-atomic-cell:goal:zero-double-release-or-policy-regression",
                     backwardRefuteProbe "global-poo-slot-atomic-cell:attack:raw-box-double-release-race"]
  bind: epistemicSedimentationGrapharProtocol entry: epistemicSedimentationGrapharEntry
    require_probes: [conformanceProbe "epistemic-sedimentation-graphar:quint-loader-check",
                     goalAttackProbe "epistemic-sedimentation-graphar:goal:epistemic-sediment-rebuilds-corner",
                     goalAttackProbe "epistemic-sedimentation-graphar:goal:epistemic-sedimentation-graphar-safety",
                     optimizationRefuteProbe "epistemic-sedimentation-graphar:attack:sediment-naive-ttl-eviction"]
  bind: physicalGrapharWorklistDredProtocol entry: physicalGrapharWorklistDredEntry
    require_probes: [conformanceProbe "physical-graphar-worklist-dred:quint-loader-check",
                     goalAttackProbe "physical-graphar-worklist-dred:goal:worklist-dred-reboot-corner",
                     goalAttackProbe "physical-graphar-worklist-dred:goal:physical-graphar-worklist-dred-safety",
                     algebraicLawRefuteProbe "physical-graphar-worklist-dred:attack:worklist-dred-cyclic-zombie"]
  bind: lineageEvidenceCausalQualityProtocol entry: lineageEvidenceCausalQualityEntry
    require_probes: [conformanceProbe "lineage-evidence-causal-quality:quint-loader-check",
                     goalAttackProbe "lineage-evidence-causal-quality:goal:causal-quality-milestone-corner",
                     goalAttackProbe "lineage-evidence-causal-quality:goal:lineage-evidence-causal-quality-safety",
                     theoreticalBoundRefuteProbe "lineage-evidence-causal-quality:attack:pareto-goodhart-rank0"]
  bind: servingAccelerationConvergenceProtocol entry: servingAccelerationConvergenceEntry
    require_probes: [goalAttackProbe "serving-acceleration-convergence:goal:serving-acceleration-master-invariants",
                     goalAttackProbe "serving-acceleration-convergence:goal:reach-deferred-dense-arena-quiescent-upgrade",
                     backwardRefuteProbe "serving-acceleration-convergence:attack:cross-model-jit-contamination",
                     backwardRefuteProbe "serving-acceleration-convergence:attack:active-turn-or-moe-arena-upgrade-stall",
                     backwardRefuteProbe "serving-acceleration-convergence:attack:deferred-dense-arena-stuck-unupgraded",
                     backwardRefuteProbe "serving-acceleration-convergence:attack:stochastic-or-overflow-jit-graft",
                     backwardReachProbe "serving-acceleration-convergence:attack:converged-serving-session"]
  bind: globalAtomicCellZeroRawBoxProtocol entry: globalAtomicCellZeroRawBoxEntry
    require_probes: [boundaryKillProbe "global-atomic-cell-zero-raw-box:dag-effects-dtype-bridge-and-hybrid-wave-bounds",
                     concurrencyKillProbe "global-atomic-cell-zero-raw-box:concurrent-aux-swap-and-children-branch-storm",
                     goalAttackProbe "global-atomic-cell-zero-raw-box:goal:prune-abort-aux-take-once-and-branch-corner",
                     goalAttackProbe "global-atomic-cell-zero-raw-box:goal:zero-double-aux-claim-or-counter-regression",
                     backwardRefuteProbe "global-atomic-cell-zero-raw-box:attack:raw-box-aux-thunk-double-invoke-race"]
  bind: epistemicCausalCutAdmissionProtocol entry: epistemicCausalCutAdmissionEntry
    require_probes: [conformanceProbe "epistemic-causal-cut-admission:quint-loader-check",
                     goalAttackProbe "epistemic-causal-cut-admission:goal:epistemic-causal-cut-linearized-corner",
                     goalAttackProbe "epistemic-causal-cut-admission:goal:epistemic-causal-cut-admission-safety",
                     optimizationRefuteProbe "epistemic-causal-cut-admission:attack:causal-cut-naive-recency-counterexample"]
  bind: epistemicStateAlgebraProtocol entry: epistemicStateAlgebraEntry
    require_probes: [conformanceProbe "epistemic-state-algebra:quint-loader-check",
                     goalAttackProbe "epistemic-state-algebra:goal:epistemic-state-algebra-repair-and-bridge-corner",
                     goalAttackProbe "epistemic-state-algebra:goal:epistemic-state-algebra-safety",
                     algebraicLawRefuteProbe "epistemic-state-algebra:attack:epistemic-affine-commutativity-counterexample"]
  bind: singleMachineMemoryFloorResidencyProtocol entry: singleMachineMemoryFloorResidencyEntry
    require_probes: [conformanceProbe "single-machine-memory-floor-residency:quint-loader-check",
                     goalAttackProbe "single-machine-memory-floor-residency:goal:memory-floor-aux-hibernate-and-primary-corner",
                     goalAttackProbe "single-machine-memory-floor-residency:goal:memory-floor-master-safety",
                     theoreticalBoundRefuteProbe "single-machine-memory-floor-residency:attack:memory-floor-naive-static-oversubscribe-counterexample"]
  bind: epistemicMemoryBeliefRevisionProtocol entry: epistemicMemoryBeliefRevisionEntry
    require_probes: [conformanceProbe "epistemic-memory-belief-revision:quint-loader-check",
                     goalAttackProbe "epistemic-memory-belief-revision:goal:memory-dred-heal-and-alt-preserve-corner",
                     goalAttackProbe "epistemic-memory-belief-revision:goal:temporal-entropy-memory-evolution-safety",
                     optimizationRefuteProbe "epistemic-memory-belief-revision:attack:memory-blind-overdelete-counterexample"]
  bind: epistemicMvccSexprInterlockProtocol entry: epistemicMvccSexprInterlockEntry
    require_probes: [conformanceProbe "epistemic-mvcc-sexpr-interlock:quint-loader-check",
                     goalAttackProbe "epistemic-mvcc-sexpr-interlock:goal:mvcc-lateral-witness-and-whatif-skip-corner",
                     goalAttackProbe "epistemic-mvcc-sexpr-interlock:goal:org-sexpr-lateral-mvcc-mcone-safety",
                     algebraicLawRefuteProbe "epistemic-mvcc-sexpr-interlock:attack:mvcc-whatif-committed-leak-counterexample"]
  bind: epistemicFabricGovernorProtocol entry: epistemicFabricGovernorEntry
    require_probes: [conformanceProbe "epistemic-fabric-governor:quint-loader-check",
                     goalAttackProbe "epistemic-fabric-governor:goal:fabric-graft-replay-and-sink-tail-corner",
                     goalAttackProbe "epistemic-fabric-governor:goal:epistemic-fabric-governor-master-safety",
                     theoreticalBoundRefuteProbe "epistemic-fabric-governor:attack:fabric-naive-sink-tail-evict-counterexample"]
  bind: globalAtomicBoxCasRmwProtocol entry: globalAtomicBoxCasRmwEntry
    require_probes: [boundaryKillProbe "global-atomic-box-cas-rmw:atomic-cell-ops-cas-and-header-bounds",
                     concurrencyKillProbe "global-atomic-box-cas-rmw:concurrent-8thread-cas-rmw-and-allocator-storm",
                     goalAttackProbe "global-atomic-box-cas-rmw:goal:cas-rmw-slot-cap-and-drain-corner",
                     goalAttackProbe "global-atomic-box-cas-rmw:goal:zero-lost-update-or-dup-slot-regression",
                     backwardRefuteProbe "global-atomic-box-cas-rmw:attack:nonatomic-rmw-lost-update-race"]
  bind: executionResidencyGovernorProtocol entry: executionResidencyGovernorEntry
    require_probes: [conformanceProbe "execution-residency-governor:quint-loader-check",
                     goalAttackProbe "execution-residency-governor:goal:exec-residency-breaker-and-recycle-corner",
                     goalAttackProbe "execution-residency-governor:goal:execution-residency-governor-master-safety",
                     optimizationRefuteProbe "execution-residency-governor:attack:exec-residency-high-pressure-stale-release-counterexample"]
  bind: sparseExpertResidencyProtocol entry: sparseExpertResidencyEntry
    require_probes: [conformanceProbe "sparse-expert-residency:quint-loader-check",
                     goalAttackProbe "sparse-expert-residency:goal:sparse-expert-wave-pin-and-pressure-shift-corner",
                     goalAttackProbe "sparse-expert-residency:goal:sparse-expert-residency-master-safety",
                     theoreticalBoundRefuteProbe "sparse-expert-residency:attack:sparse-expert-naive-pinned-evict-counterexample"]
  bind: jointToolEffectHandoffRewindProtocol entry: jointToolEffectHandoffRewindEntry
    require_probes: [conformanceProbe "joint-tool-effect-handoff-rewind:quint-loader-check",
                     goalAttackProbe "joint-tool-effect-handoff-rewind:goal:joint-tool-commit-reject-and-floor-breach-corner",
                     goalAttackProbe "joint-tool-effect-handoff-rewind:goal:joint-tool-effect-handoff-rewind-master-safety",
                     algebraicLawRefuteProbe "joint-tool-effect-handoff-rewind:attack:joint-tool-ghost-handoff-floor-breach-counterexample"]
  bind: epistemicContextDrafterProtocol entry: epistemicContextDrafterEntry
    require_probes: [conformanceProbe "epistemic-context-drafter:quint-loader-check",
                     goalAttackProbe "epistemic-context-drafter:goal:bpat-runway-and-epistemic-draft-corner",
                     goalAttackProbe "epistemic-context-drafter:goal:bpat-epistemic-draft-master-safety",
                     algebraicLawRefuteProbe "epistemic-context-drafter:attack:epistemic-drafter-zombie-crossmodel-counterexample"]
  bind: hybridComputeOffloadRouterProtocol entry: hybridComputeOffloadRouterEntry
    require_probes: [conformanceProbe "hybrid-compute-offload-router:quint-loader-check",
                     goalAttackProbe "hybrid-compute-offload-router:goal:bitplane-upgrade-cpu-lane-and-shed-corner",
                     goalAttackProbe "hybrid-compute-offload-router:goal:hybrid-offload-bitplane-master-safety",
                     optimizationRefuteProbe "hybrid-compute-offload-router:attack:hybrid-offload-naive-cold-p1-prefill-starve-counterexample"]
  bind: stdEpistemicSyncGovernorProtocol entry: stdEpistemicSyncGovernorEntry
    require_probes: [conformanceProbe "std-epistemic-sync-governor:quint-loader-check",
                     goalAttackProbe "std-epistemic-sync-governor:goal:std-sync-tlb-pack-vm-bundle-corner",
                     goalAttackProbe "std-epistemic-sync-governor:goal:std-epistemic-sync-master-safety",
                     theoreticalBoundRefuteProbe "std-epistemic-sync-governor:attack:std-sync-symlink-neg-offset-counterexample"]
  bind: weightWiringAndAttentionCertProtocol entry: weightWiringAndAttentionCertEntry
    require_probes: [goalAttackProbe "weight-wiring-and-attention-cert:goal:weight-wiring-and-cert-master-invariants",
                     goalAttackProbe "weight-wiring-and-attention-cert:goal:reach-shared-wiring-and-zero-ulp-cert-convergence",
                     backwardRefuteProbe "weight-wiring-and-attention-cert:attack:uaf-close-during-active-prefetch",
                     backwardRefuteProbe "weight-wiring-and-attention-cert:attack:prefetch-during-active-turn-or-low-ram",
                     backwardRefuteProbe "weight-wiring-and-attention-cert:attack:non-zero-ulp-or-active-turn-cert-upgrade",
                     backwardRefuteProbe "weight-wiring-and-attention-cert:attack:oversized-entropy-sensor-or-invalid-map",
                     backwardReachProbe "weight-wiring-and-attention-cert:attack:safe-shared-wiring-and-cert-convergence"]
  bind: globalAtomicFxboxAndLexicalCasRmwProtocol entry: globalAtomicFxboxAndLexicalCasRmwEntry
    require_probes: [boundaryKillProbe "global-atomic-fxbox-and-lexical-cas-rmw:fxbox-cas-and-route-dispatch-bounds",
                     concurrencyKillProbe "global-atomic-fxbox-and-lexical-cas-rmw:concurrent-8thread-fxbox-xor-and-route-storm",
                     goalAttackProbe "global-atomic-fxbox-and-lexical-cas-rmw:goal:fxbox-xor-clamp-route-and-fifo-corner",
                     goalAttackProbe "global-atomic-fxbox-and-lexical-cas-rmw:goal:zero-lost-xor-or-double-pop-regression",
                     backwardRefuteProbe "global-atomic-fxbox-and-lexical-cas-rmw:attack:fxbox-xor-lost-digest-race"]
  bind: residencyBorrowHeadroomProtocol entry: residencyBorrowHeadroomEntry
    require_probes: [conformanceProbe "residency-borrow-headroom:quint-loader-check",
                     goalAttackProbe "residency-borrow-headroom:goal:residency-borrow-hibernate-and-burn-corner",
                     goalAttackProbe "residency-borrow-headroom:goal:residency-borrow-headroom-master-safety",
                     theoreticalBoundRefuteProbe "residency-borrow-headroom:attack:residency-headroom-naive-warn-aux-counterexample"]
  bind: eventLatchAndDispatchProtocol entry: eventLatchAndDispatchEntry
    require_probes: [conformanceProbe "event-latch-and-dispatch:quint-loader-check",
                     goalAttackProbe "event-latch-and-dispatch:goal:event-latch-epoch-and-close-corner",
                     goalAttackProbe "event-latch-and-dispatch:goal:event-latch-and-dispatch-master-safety",
                     algebraicLawRefuteProbe "event-latch-and-dispatch:attack:event-latch-lost-wakeup-and-close-counterexample"]
  bind: epistemicBpatUnifiedCoordinatorProtocol entry: epistemicBpatUnifiedCoordinatorEntry
    require_probes: [conformanceProbe "epistemic-bpat-unified-coordinator:quint-loader-check",
                     goalAttackProbe "epistemic-bpat-unified-coordinator:goal:unified-beyond-bandwidth-fanout-hydration-and-wave-corner",
                     goalAttackProbe "epistemic-bpat-unified-coordinator:goal:unified-beyond-bandwidth-master-safety",
                     optimizationRefuteProbe "epistemic-bpat-unified-coordinator:attack:unified-bpat-unconfined-moe-and-crossmodel-counterexample"]
  bind: epistemicScaleFreeClosureProtocol entry: epistemicScaleFreeClosureEntry
    require_probes: [conformanceProbe "epistemic-scale-free-closure:quint-loader-check",
                     goalAttackProbe "epistemic-scale-free-closure:goal:scale-free-cold-boot-entropy-and-mcone-corner",
                     goalAttackProbe "epistemic-scale-free-closure:goal:scale-free-autonomous-closure-master-safety",
                     theoreticalBoundRefuteProbe "epistemic-scale-free-closure:attack:scale-free-calm-floor-breach-and-full-manifest-counterexample"]
  bind: stillArenaShmRingProtocol entry: stillArenaShmRingEntry
    require_probes: [conformanceProbe "still-arena-shm-ring:quint-loader-check",
                     goalAttackProbe "still-arena-shm-ring:goal:still-arena-ring-seal-and-close-corner",
                     goalAttackProbe "still-arena-shm-ring:goal:still-arena-shm-ring-master-safety",
                     algebraicLawRefuteProbe "still-arena-shm-ring:attack:still-ring-unaligned-stride-and-overflow-counterexample"]
  bind: coherentServingLeaseGovernorProtocol entry: coherentServingLeaseGovernorEntry
    require_probes: [conformanceProbe "coherent-serving-lease-governor:quint-loader-check",
                     goalAttackProbe "coherent-serving-lease-governor:goal:coherent-lease-semantic-bump-and-bundle-corner",
                     goalAttackProbe "coherent-serving-lease-governor:goal:coherent-lease-governor-master-safety",
                     optimizationRefuteProbe "coherent-serving-lease-governor:attack:coherent-lease-naive-unaligned-and-stale-commit-counterexample"]
  bind: epistemicDeltaSedimentHoloProtocol entry: epistemicDeltaSedimentHoloEntry
    require_probes: [conformanceProbe "epistemic-delta-sediment-holo:quint-loader-check",
                     goalAttackProbe "epistemic-delta-sediment-holo:goal:delta-sediment-interwave-and-endogenous-corner",
                     goalAttackProbe "epistemic-delta-sediment-holo:goal:delta-sediment-interwave-master-safety",
                     theoreticalBoundRefuteProbe "epistemic-delta-sediment-holo:attack:delta-sediment-historical-rewrite-and-cross-tenant-counterexample"]
  bind: thinkRiskConformalSemiringProtocol entry: thinkRiskConformalSemiringEntry
    require_probes: [conformanceProbe "think-risk-conformal-semiring:quint-loader-check",
                     goalAttackProbe "think-risk-conformal-semiring:goal:conformal-semiring-cegar-and-epoch-corner",
                     goalAttackProbe "think-risk-conformal-semiring:goal:conformal-semiring-three-axioms-master-safety",
                     algebraicLawRefuteProbe "think-risk-conformal-semiring:attack:conformal-semiring-naive-max-risk-dogmatic-halt-counterexample"]
  bind: shannonEntropyTreeGovernorProtocol entry: shannonEntropyTreeGovernorEntry
    require_probes: [conformanceProbe "shannon-entropy-tree-governor:quint-loader-check",
                     goalAttackProbe "shannon-entropy-tree-governor:goal:entropy-governor-high-surprisal-and-lazy-flush-corner",
                     goalAttackProbe "shannon-entropy-tree-governor:goal:entropy-governor-lazy-tape-master-safety",
                     optimizationRefuteProbe "shannon-entropy-tree-governor:attack:entropy-governor-maxwell-demon-observer-breach-counterexample"]
  bind: entropyFeedbackTelemetryProtocol entry: entropyFeedbackTelemetryEntry
    require_probes: [goalAttackProbe "entropy-feedback-telemetry:goal:entropy-feedback-telemetry-master-invariants",
                     goalAttackProbe "entropy-feedback-telemetry:goal:reach-calm-boost-surprisal-contract-and-wired-telemetry",
                     backwardRefuteProbe "entropy-feedback-telemetry:attack:stale-nonce-replay",
                     backwardRefuteProbe "entropy-feedback-telemetry:attack:nan-or-negative-entropy-bypass",
                     backwardRefuteProbe "entropy-feedback-telemetry:attack:high-surprisal-unthrottled-widening",
                     backwardRefuteProbe "entropy-feedback-telemetry:attack:oversized-or-overflow-telemetry",
                     backwardReachProbe "entropy-feedback-telemetry:attack:safe-entropy-feedback-and-telemetry"]
  bind: globalAtomicToctouAndOwnershipTakeProtocol entry: globalAtomicToctouAndOwnershipTakeEntry
    require_probes: [boundaryKillProbe "global-atomic-toctou-and-ownership-take:atomic-take-latch-watermark-and-lowered-bounds",
                     concurrencyKillProbe "global-atomic-toctou-and-ownership-take:concurrent-8thread-double-free-and-signal-storm",
                     goalAttackProbe "global-atomic-toctou-and-ownership-take:goal:take-latch-watermark-flag-and-snap-corner",
                     goalAttackProbe "global-atomic-toctou-and-ownership-take:goal:zero-double-free-or-watermark-regression",
                     backwardRefuteProbe "global-atomic-toctou-and-ownership-take:attack:unlocked-toctou-double-free-race"]
  bind: byteDfaBpeJumpRefinementProtocol entry: byteDfaBpeJumpRefinementEntry
    require_probes: [conformanceProbe "byte-dfa-bpe-jump-refinement:quint-loader-check",
                     goalAttackProbe "byte-dfa-bpe-jump-refinement:goal:byte-dfa-continuation-repair-and-release-corner",
                     goalAttackProbe "byte-dfa-bpe-jump-refinement:goal:byte-dfa-continuation-repair-master-safety",
                     optimizationRefuteProbe "byte-dfa-bpe-jump-refinement:attack:byte-dfa-naive-out-degree-one-bpe-split-counterexample"]
  bind: ascentFederatedLineageOracleProtocol entry: ascentFederatedLineageOracleEntry
    require_probes: [conformanceProbe "ascent-federated-lineage-oracle:quint-loader-check",
                     goalAttackProbe "ascent-federated-lineage-oracle:goal:ascent-federated-lineage-promote-and-seq-corner",
                     goalAttackProbe "ascent-federated-lineage-oracle:goal:ascent-federated-lineage-governance-master-safety",
                     algebraicLawRefuteProbe "ascent-federated-lineage-oracle:attack:ascent-lineage-multihop-smuggling-and-cycle-counterexample"]
  bind: epistemicGainCalibrationGovernorProtocol entry: epistemicGainCalibrationGovernorEntry
    require_probes: [conformanceProbe "epistemic-gain-calibration-governor:quint-loader-check",
                     goalAttackProbe "epistemic-gain-calibration-governor:goal:epistemic-regime-hot-jit-and-disjoint-edit-corner",
                     goalAttackProbe "epistemic-gain-calibration-governor:goal:epistemic-regime-calibration-master-safety",
                     theoreticalBoundRefuteProbe "epistemic-gain-calibration-governor:attack:epistemic-governor-negative-roi-and-double-tax-counterexample"]
  bind: globalAtomicSingletonReplaceAndOrderingProtocol entry: globalAtomicSingletonReplaceAndOrderingEntry
    require_probes: [boundaryKillProbe "global-atomic-singleton-replace-and-ordering:singleton-replace-phase-and-still-slab-bounds",
                     concurrencyKillProbe "global-atomic-singleton-replace-and-ordering:concurrent-8thread-singleton-replace-and-yield-storm",
                     goalAttackProbe "global-atomic-singleton-replace-and-ordering:goal:singleton-replace-phase-and-ordering-corner",
                     goalAttackProbe "global-atomic-singleton-replace-and-ordering:goal:zero-singleton-leak-double-free-or-stale-read",
                     backwardRefuteProbe "global-atomic-singleton-replace-and-ordering:attack:unlocked-lazy-singleton-split-brain-leak"]
  bind: epistemicDeltaCompactionFocalProtocol entry: epistemicDeltaCompactionFocalEntry
    require_probes: [conformanceProbe "epistemic-delta-compaction-focal:quint-loader-check",
                     goalAttackProbe "epistemic-delta-compaction-focal:goal:ics-delta-compaction-and-super-focal-corner",
                     goalAttackProbe "epistemic-delta-compaction-focal:goal:ics-delta-compaction-focal-master-safety",
                     optimizationRefuteProbe "epistemic-delta-compaction-focal:attack:delta-compaction-naive-uncompacted-and-bleed-counterexample"]
  bind: losslessGemvCegarPlannerProtocol entry: losslessGemvCegarPlannerEntry
    require_probes: [conformanceProbe "lossless-gemv-cegar-planner:quint-loader-check",
                     goalAttackProbe "lossless-gemv-cegar-planner:goal:coal-amx-cegar-wave-and-regime-corner",
                     goalAttackProbe "lossless-gemv-cegar-planner:goal:coal-amx-cegar-master-safety",
                     optimizationRefuteProbe "lossless-gemv-cegar-planner:attack:lossless-gemv-naive-uncoalesced-and-full-tail-counterexample"]
  bind: bitemporalFederatedLineageProtocol entry: bitemporalFederatedLineageEntry
    require_probes: [conformanceProbe "bitemporal-federated-lineage:quint-loader-check",
                     goalAttackProbe "bitemporal-federated-lineage:goal:bitemporal-lineage-audit-and-quota-corner",
                     goalAttackProbe "bitemporal-federated-lineage:goal:bitemporal-lineage-audit-master-safety",
                     algebraicLawRefuteProbe "bitemporal-federated-lineage:attack:federated-lineage-tampered-digest-and-frozen-slot-counterexample"]
  bind: globalSeqlockFenceSafetyProtocol entry: globalSeqlockFenceSafetyEntry
    require_probes: [boundaryKillProbe "global-seqlock-fence-safety:still-slab-seqlock-fences-and-bounds",
                     concurrencyKillProbe "global-seqlock-fence-safety:concurrent-8thread-seqlock-fence-storm",
                     goalAttackProbe "global-seqlock-fence-safety:goal:seqlock-fenced-write-retry-and-clean-read-corner",
                     goalAttackProbe "global-seqlock-fence-safety:goal:zero-torn-snapshot-or-arm64-reorder",
                     backwardRefuteProbe "global-seqlock-fence-safety:attack:unfenced-arm64-seqlock-load-sinking-torn-read"]
  bind: emmuStratifiedQuantCowProtocol entry: emmuStratifiedQuantCowEntry
    require_probes: [conformanceProbe "emmu-stratified-quant-cow:quint-loader-check",
                     goalAttackProbe "emmu-stratified-quant-cow:goal:emmu-stratified-cow-and-recall-corner",
                     goalAttackProbe "emmu-stratified-quant-cow:goal:emmu-stratified-cow-master-safety",
                     optimizationRefuteProbe "emmu-stratified-quant-cow:attack:stratified-quant-naive-uniform-fp16-and-undirected-round-counterexample"]
  bind: emmuStreamingFabricCodecProtocol entry: emmuStreamingFabricCodecEntry
    require_probes: [conformanceProbe "emmu-streaming-fabric-codec:quint-loader-check",
                     goalAttackProbe "emmu-streaming-fabric-codec:goal:emmu-federated-fabric-park-and-cow-corner",
                     goalAttackProbe "emmu-streaming-fabric-codec:goal:emmu-federated-fabric-master-safety",
                     algebraicLawRefuteProbe "emmu-streaming-fabric-codec:attack:fabric-codec-cyclic-parent-and-tampered-mac-counterexample"]
  bind: longHorizonLineageCoordinatorProtocol entry: longHorizonLineageCoordinatorEntry
    require_probes: [conformanceProbe "long-horizon-lineage-coordinator:quint-loader-check",
                     goalAttackProbe "long-horizon-lineage-coordinator:goal:long-horizon-lineage-seal-and-excise-corner",
                     goalAttackProbe "long-horizon-lineage-coordinator:goal:long-horizon-lineage-master-safety",
                     theoreticalBoundRefuteProbe "long-horizon-lineage-coordinator:attack:long-horizon-flat-unsealed-drift-and-dead-branch-counterexample"]
  bind: resumableWiringAndHolographicMoeProtocol entry: resumableWiringAndHolographicMoeEntry
    require_probes: [goalAttackProbe "resumable-wiring-and-holographic-moe:goal:resumable-wiring-and-holographic-moe-master-invariants",
                     goalAttackProbe "resumable-wiring-and-holographic-moe:goal:reach-resumed-wiring-holographic-sync-and-clean-close",
                     backwardRefuteProbe "resumable-wiring-and-holographic-moe:attack:double-turn-release-underflow",
                     backwardRefuteProbe "resumable-wiring-and-holographic-moe:attack:resume-wiring-during-active-turn-or-cancel",
                     backwardRefuteProbe "resumable-wiring-and-holographic-moe:attack:dense-or-inflight-holographic-moe-attach",
                     backwardRefuteProbe "resumable-wiring-and-holographic-moe:attack:session-close-leaks-holographic-buffers",
                     backwardReachProbe "resumable-wiring-and-holographic-moe:attack:safe-resumable-wiring-and-holographic-moe"]
  bind: plasTreeReshaperProtocol entry: plasTreeReshaperEntry
    require_probes: [conformanceProbe "plas-tree-reshaper:quint-loader-check",
                     goalAttackProbe "plas-tree-reshaper:goal:plas-scheduler-fairness-schedule-and-conservation-corner",
                     goalAttackProbe "plas-tree-reshaper:goal:plas-scheduler-fairness-master-safety",
                     optimizationRefuteProbe "plas-tree-reshaper:attack:plas-reshaper-naive-unamortized-and-unsorted-counterexample"]
  bind: overclockParetoCalibrationProtocol entry: overclockParetoCalibrationEntry
    require_probes: [conformanceProbe "overclock-pareto-calibration:quint-loader-check",
                     goalAttackProbe "overclock-pareto-calibration:goal:online-pareto-calibration-accept-reject-corner",
                     goalAttackProbe "overclock-pareto-calibration:goal:online-pareto-calibration-master-safety",
                     optimizationRefuteProbe "overclock-pareto-calibration:attack:pareto-uncapped-sybil-and-non-ulp-custody-counterexample"]
  bind: bitemporalConeEvalProtocol entry: bitemporalConeEvalEntry
    require_probes: [conformanceProbe "bitemporal-cone-eval:quint-loader-check",
                     goalAttackProbe "bitemporal-cone-eval:goal:bitemporal-mcone-rewind-and-frontier-corner",
                     goalAttackProbe "bitemporal-cone-eval:goal:bitemporal-mcone-master-safety",
                     algebraicLawRefuteProbe "bitemporal-cone-eval:attack:bitemporal-cone-single-axis-and-unobserved-bypass-counterexample"]
  bind: globalSharedTableAndAtomicStatsSafetyProtocol entry: globalSharedTableAndAtomicStatsSafetyEntry
    require_probes: [boundaryKillProbe "global-shared-table-and-atomic-stats-safety:cow-gated-table-and-atomic-stats-bounds",
                     concurrencyKillProbe "global-shared-table-and-atomic-stats-safety:concurrent-8thread-table-and-stats-storm",
                     goalAttackProbe "global-shared-table-and-atomic-stats-safety:goal:cow-gated-table-and-atomic-stats-corner",
                     goalAttackProbe "global-shared-table-and-atomic-stats-safety:goal:zero-lost-increments-or-bucket-corruption",
                     backwardRefuteProbe "global-shared-table-and-atomic-stats-safety:attack:unlocked-stats-vector-rmw-lost-increment"]
  bind: diamondSuffixSalvageProtocol entry: diamondSuffixSalvageEntry
    require_probes: [conformanceProbe "diamond-suffix-salvage:quint-loader-check",
                     goalAttackProbe "diamond-suffix-salvage:goal:emmu-shortlist-diamond-wave-and-single-root-corner",
                     goalAttackProbe "diamond-suffix-salvage:goal:emmu-shortlist-diamond-master-safety",
                     optimizationRefuteProbe "diamond-suffix-salvage:attack:diamond-suffix-naive-dfs-and-approx-zero-ulp-counterexample"]
  bind: moeSpineShaperProtocol entry: moeSpineShaperEntry
    require_probes: [conformanceProbe "moe-spine-shaper:quint-loader-check",
                     goalAttackProbe "moe-spine-shaper:goal:moe-ple-burst-active-pinned-wave-corner",
                     goalAttackProbe "moe-spine-shaper:goal:moe-ple-burst-master-safety",
                     optimizationRefuteProbe "moe-spine-shaper:attack:moe-spine-naive-wide-fork-union-blowup-counterexample"]
  bind: suffixAutomatonDrafterProtocol entry: suffixAutomatonDrafterEntry
    require_probes: [conformanceProbe "suffix-automaton-drafter:quint-loader-check",
                     goalAttackProbe "suffix-automaton-drafter:goal:draft-provider-mixed-depth-tree-corner",
                     goalAttackProbe "suffix-automaton-drafter:goal:draft-provider-mixed-depth-master-safety",
                     algebraicLawRefuteProbe "suffix-automaton-drafter:attack:suffix-automaton-naive-short-match-and-dup-trie-counterexample"]
  bind: longHorizonResumableCoordinatorProtocol entry: longHorizonResumableCoordinatorEntry
    require_probes: [conformanceProbe "long-horizon-resumable-coordinator:quint-loader-check",
                     goalAttackProbe "long-horizon-resumable-coordinator:goal:resumable-async-microkernel-commit-and-version-corner",
                     goalAttackProbe "long-horizon-resumable-coordinator:goal:resumable-async-microkernel-master-safety",
                     optimizationRefuteProbe "long-horizon-resumable-coordinator:attack:long-horizon-resumable-naive-stale-branch-and-unverified-drift-counterexample"]
  bind: globalMixedAtomicStructAndLatchOrderingSafetyProtocol entry: globalMixedAtomicStructAndLatchOrderingSafetyEntry
    require_probes: [boundaryKillProbe "global-mixed-atomic-struct-and-latch-ordering-safety:clos-latch-and-residency-bounds",
                     concurrencyKillProbe "global-mixed-atomic-struct-and-latch-ordering-safety:concurrent-8thread-mixed-atomic-storm",
                     goalAttackProbe "global-mixed-atomic-struct-and-latch-ordering-safety:goal:monotonic-clos-ordered-latch-and-gated-residency-corner",
                     goalAttackProbe "global-mixed-atomic-struct-and-latch-ordering-safety:goal:zero-epoch-regression-latch-reorder-or-budget-breach",
                     backwardRefuteProbe "global-mixed-atomic-struct-and-latch-ordering-safety:attack:unlocked-clos-fast-fn-epoch-regression"]
  bind: certificateMorphAndSwapGuardProtocol entry: certificateMorphAndSwapGuardEntry
    require_probes: [goalAttackProbe "certificate-morph-and-swap-guard:goal:certificate-morph-and-swap-guard-master-invariants",
                     goalAttackProbe "certificate-morph-and-swap-guard:goal:reach-relaxed-cert-swap-guarded-wiring-and-tjit-commit",
                     backwardRefuteProbe "certificate-morph-and-swap-guard:attack:spike-or-low-margin-fails-to-snap-zero-ulp",
                     backwardRefuteProbe "certificate-morph-and-swap-guard:attack:caller-floor-weakened-under-calm-entropy",
                     backwardRefuteProbe "certificate-morph-and-swap-guard:attack:heavy-arena-pack-under-swap-pressure",
                     backwardRefuteProbe "certificate-morph-and-swap-guard:attack:split-brain-dual-accelerator-cert-or-dropped-tjit-hit",
                     backwardReachProbe "certificate-morph-and-swap-guard:attack:safe-certificate-morph-and-swap-guard"]
  bind: intervalPrunerProtocol entry: intervalPrunerEntry
    require_probes: [conformanceProbe "interval-pruner:quint-loader-check",
                     goalAttackProbe "interval-pruner:goal:pruner-cegar-fast-and-fallback-corner",
                     goalAttackProbe "interval-pruner:goal:pruner-cegar-master-safety",
                     optimizationRefuteProbe "interval-pruner:attack:interval-pruner-naive-inward-rounding-and-margin-collapse-counterexample"]
  bind: utfBpeNormalizerProtocol entry: utfBpeNormalizerEntry
    require_probes: [conformanceProbe "utf-bpe-normalizer:quint-loader-check",
                     goalAttackProbe "utf-bpe-normalizer:goal:bpe-utf8-consume-and-emit-corner",
                     goalAttackProbe "utf-bpe-normalizer:goal:bpe-utf8-master-safety",
                     algebraicLawRefuteProbe "utf-bpe-normalizer:attack:utf-bpe-naive-mid-utf8-split-and-unbounded-coalesce-counterexample"]
  bind: quantCodecsProtocol entry: quantCodecsEntry
    require_probes: [conformanceProbe "quant-codecs:quint-loader-check",
                     goalAttackProbe "quant-codecs:goal:dtype-traits-quant-multistep-corner",
                     goalAttackProbe "quant-codecs:goal:dtype-traits-quant-master-safety",
                     optimizationRefuteProbe "quant-codecs:attack:quant-codecs-naive-nan-overflow-and-unclamped-e8m0-counterexample"]
  bind: moeExfoldTripathProtocol entry: moeExfoldTripathEntry
    require_probes: [conformanceProbe "moe-exfold-tripath:quint-loader-check",
                     goalAttackProbe "moe-exfold-tripath:goal:exfold-tripath-fanin-and-reduction-corner",
                     goalAttackProbe "moe-exfold-tripath:goal:exfold-tripath-master-safety",
                     optimizationRefuteProbe "moe-exfold-tripath:attack:moe-exfold-naive-spine-fold-and-fanin-overflow-counterexample"]
  bind: completionGateFifoSafetyProtocol entry: completionGateFifoSafetyEntry
    require_probes: [boundaryKillProbe "completion-gate-fifo-safety:clh-fifo-handoff-and-unwind-bounds",
                     concurrencyKillProbe "completion-gate-fifo-safety:concurrent-8thread-clh-mutex-storm",
                     goalAttackProbe "completion-gate-fifo-safety:goal:clh-fifo-waiter-handoff-and-exception-unwind-corner",
                     goalAttackProbe "completion-gate-fifo-safety:goal:zero-mutex-breach-or-deadlock-leak",
                     backwardRefuteProbe "completion-gate-fifo-safety:attack:completion-gate-exception-leak-or-double-owner"]
  bind: ascentSchedulerPlasSlaAdmissionProtocol entry: ascentSchedulerPlasSlaAdmissionEntry
    require_probes: [boundaryKillProbe "ascent-scheduler-plas-sla-admission:total-order-aging-and-sla-bounds",
                     concurrencyKillProbe "ascent-scheduler-plas-sla-admission:concurrent-8thread-deterministic-sort",
                     goalAttackProbe "ascent-scheduler-plas-sla-admission:goal:aged-urgent-and-plas-admission-corner",
                     goalAttackProbe "ascent-scheduler-plas-sla-admission:goal:zero-starvation-or-order-violation",
                     backwardRefuteProbe "ascent-scheduler-plas-sla-admission:attack:ascent-plas-starvation-bypass-over-aged-candidate"]
  bind: kernelTileAlgebraAndCommandRingSafetyProtocol entry: kernelTileAlgebraAndCommandRingSafetyEntry
    require_probes: [boundaryKillProbe "kernel-tile-algebra-and-command-ring-safety:tile-sram-mma-and-ring-bounds",
                     concurrencyKillProbe "kernel-tile-algebra-and-command-ring-safety:concurrent-spsc-ring-checksum-storm",
                     goalAttackProbe "kernel-tile-algebra-and-command-ring-safety:goal:ring-wrap-epoch-fence-and-tile-algebra-corner",
                     goalAttackProbe "kernel-tile-algebra-and-command-ring-safety:goal:zero-ring-overflow-underflow-or-tile-spill",
                     backwardRefuteProbe "kernel-tile-algebra-and-command-ring-safety:attack:command-ring-overflow-or-sram-spill-breach"]
  bind: modelSpecAndKernelCapabilityMatrixSafetyProtocol entry: modelSpecAndKernelCapabilityMatrixSafetyEntry
    require_probes: [boundaryKillProbe "model-spec-and-kernel-capability-matrix-safety:spec-sizing-and-audit-0ulp-bounds",
                     concurrencyKillProbe "model-spec-and-kernel-capability-matrix-safety:concurrent-8thread-audit-resolution",
                     goalAttackProbe "model-spec-and-kernel-capability-matrix-safety:goal:audit-upgrade-fast-route-reject-and-kv-sizing-corner",
                     goalAttackProbe "model-spec-and-kernel-capability-matrix-safety:goal:zero-audit-downgrade-or-unaligned-kv-block",
                     backwardRefuteProbe "model-spec-and-kernel-capability-matrix-safety:attack:audit-regime-fast-commodity-downgrade"]
  bind: deviceSlabLifecycleAndReclaimSafetyProtocol entry: deviceSlabLifecycleAndReclaimSafetyEntry
    require_probes: [boundaryKillProbe "device-slab-lifecycle-and-reclaim-safety:alignment-generation-and-reclaim-bounds",
                     concurrencyKillProbe "device-slab-lifecycle-and-reclaim-safety:concurrent-8thread-alloc-retire-reclaim-storm",
                     goalAttackProbe "device-slab-lifecycle-and-reclaim-safety:goal:slab-alloc-retire-reset-and-exact-once-reclaim-corner",
                     goalAttackProbe "device-slab-lifecycle-and-reclaim-safety:goal:zero-uaf-double-reclaim-or-slab-overflow",
                     backwardRefuteProbe "device-slab-lifecycle-and-reclaim-safety:attack:device-slab-reclaim-while-live-or-double-free"]
  bind: epistemicZeroReprefillPrewarmProtocol entry: epistemicZeroReprefillPrewarmEntry
    require_probes: [conformanceProbe "epistemic-zero-reprefill-prewarm:quint-loader-check",
                     goalAttackProbe "epistemic-zero-reprefill-prewarm:goal:zero-reprefill-focal-hop-and-prewarm-corner",
                     goalAttackProbe "epistemic-zero-reprefill-prewarm:goal:zero-reprefill-focal-prewarm-master-safety",
                     optimizationRefuteProbe "epistemic-zero-reprefill-prewarm:attack:epistemic-zero-reprefill-naive-gdn-and-swa-bleed"]
  bind: residencyVmProtocol entry: residencyVmEntry
    require_probes: [conformanceProbe "residency-vm:quint-loader-check",
                     goalAttackProbe "residency-vm:goal:vm-residency-pressure-and-ckpt-corner",
                     goalAttackProbe "residency-vm:goal:vm-residency-master-safety",
                     optimizationRefuteProbe "residency-vm:attack:residency-vm-naive-outward-evict-and-pinned-qsbr-breach"]
  bind: csrGraphProtocol entry: csrGraphEntry
    require_probes: [conformanceProbe "csr-graph:quint-loader-check",
                     goalAttackProbe "csr-graph:goal:speculative-dfa-step-corner",
                     goalAttackProbe "csr-graph:goal:speculative-dfa-master-safety",
                     algebraicLawRefuteProbe "csr-graph:attack:csr-graph-naive-cyclic-topo-and-forward-parent"]
  bind: vocabBitsetProtocol entry: vocabBitsetEntry
    require_probes: [conformanceProbe "vocab-bitset:quint-loader-check",
                     goalAttackProbe "vocab-bitset:goal:dfa-vocab-fanout-corner",
                     goalAttackProbe "vocab-bitset:goal:dfa-vocab-master-safety",
                     algebraicLawRefuteProbe "vocab-bitset:attack:vocab-bitset-naive-unmasked-tail-and-nan-argmax"]
  bind: shmSlabRingAndBatchSafetyProtocol entry: shmSlabRingAndBatchSafetyEntry
    require_probes: [boundaryKillProbe "shm-slab-ring-and-batch-safety:slot-word-metadata-clobber-and-batch-bounds",
                     concurrencyKillProbe "shm-slab-ring-and-batch-safety:concurrent-8thread-pin-seal-recycle-storm",
                     goalAttackProbe "shm-slab-ring-and-batch-safety:goal:seal-pin-retire-recycle-and-epoch-advance-corner",
                     goalAttackProbe "shm-slab-ring-and-batch-safety:goal:zero-stale-clobber-or-uaf-recycle",
                     backwardRefuteProbe "shm-slab-ring-and-batch-safety:attack:stale-epoch-seal-clobber-or-pinned-uaf-recycle"]
  bind: compilerSyncGovernorSafetyProtocol entry: compilerSyncGovernorSafetyEntry
    require_probes: [boundaryKillProbe "compiler-sync-governor-safety:epoch-fifo-oracle-and-clos-contract-bounds",
                     concurrencyKillProbe "compiler-sync-governor-safety:concurrent-8thread-admission-and-clos-storm",
                     goalAttackProbe "compiler-sync-governor-safety:goal:publish-epoch-fifo-cap-and-oracle-corner",
                     goalAttackProbe "compiler-sync-governor-safety:goal:zero-negative-epoch-stale-memo-or-torn-oracle",
                     backwardRefuteProbe "compiler-sync-governor-safety:attack:negative-epoch-or-stale-memo-bypass"]
  bind: kernelCsrDagAnalyzerSafetyProtocol entry: kernelCsrDagAnalyzerSafetyEntry
    require_probes: [boundaryKillProbe "kernel-csr-dag-analyzer-safety:spec-tree-bounds-and-critical-path",
                     concurrencyKillProbe "kernel-csr-dag-analyzer-safety:concurrent-8thread-dag-and-cert-storm",
                     goalAttackProbe "kernel-csr-dag-analyzer-safety:goal:multi-node-certified-tree-and-dirty-cone-corner",
                     goalAttackProbe "kernel-csr-dag-analyzer-safety:goal:zero-cycle-or-truncated-buffer-oob",
                     backwardRefuteProbe "kernel-csr-dag-analyzer-safety:attack:cyclic-spec-tree-or-truncated-buffer-oob"]
  bind: decisionHeadProfileContractSafetyProtocol entry: decisionHeadProfileContractSafetyEntry
    require_probes: [boundaryKillProbe "decision-head-profile-contract-safety:geometry-finite-temp-and-dir-resolve",
                     concurrencyKillProbe "decision-head-profile-contract-safety:concurrent-8thread-derive-and-fault-storm",
                     goalAttackProbe "decision-head-profile-contract-safety:goal:derived-override-and-fault-accounting-corner",
                     goalAttackProbe "decision-head-profile-contract-safety:goal:zero-invalid-geometry-or-nonfinite-calibration",
                     backwardRefuteProbe "decision-head-profile-contract-safety:attack:indivisible-heads-or-infinite-temperature-admit"]
  bind: epistemicAnnihilationConfigSafetyProtocol entry: epistemicAnnihilationConfigSafetyEntry
    require_probes: [boundaryKillProbe "epistemic-annihilation-config-safety:four-dim-envelope-and-mandatory-0ulp-bounds",
                     concurrencyKillProbe "epistemic-annihilation-config-safety:concurrent-8thread-layer-compose-storm",
                     goalAttackProbe "epistemic-annihilation-config-safety:goal:four-dimensional-enabled-envelope-corner",
                     goalAttackProbe "epistemic-annihilation-config-safety:goal:zero-unsafe-annihilation-config-admission",
                     backwardRefuteProbe "epistemic-annihilation-config-safety:attack:below-floor-cutoff-or-disabled-0ulp-guard"]
  bind: blueprintPortContractSafetyProtocol entry: blueprintPortContractSafetyEntry
    require_probes: [boundaryKillProbe "blueprint-port-contract-safety:port-residency-dps-and-dangling-bounds",
                     concurrencyKillProbe "blueprint-port-contract-safety:concurrent-8thread-dag-verify-storm",
                     goalAttackProbe "blueprint-port-contract-safety:goal:fused-dps-and-explicit-migration-corner",
                     goalAttackProbe "blueprint-port-contract-safety:goal:zero-silent-cross-tier-or-dispatch-drift",
                     backwardRefuteProbe "blueprint-port-contract-safety:attack:negative-saved-dispatch-or-dangling-cross-tier-admit"]
  bind: tileGeometryLayoutSafetyProtocol entry: tileGeometryLayoutSafetyEntry
    require_probes: [boundaryKillProbe "tile-geometry-layout-safety:affine-layout-pow2-coop-bijection-and-ir",
                     concurrencyKillProbe "tile-geometry-layout-safety:concurrent-8thread-coop-encode-decode-storm",
                     goalAttackProbe "tile-geometry-layout-safety:goal:multi-pass-bank-conflict-free-coop-plan-corner",
                     goalAttackProbe "tile-geometry-layout-safety:goal:zero-roundtrip-mismatch-or-bank-conflict",
                     backwardRefuteProbe "tile-geometry-layout-safety:attack:non-pow2-threads-per-row-shift-misindex"]
  bind: loopedDepthConfigAndSlotSafetyProtocol entry: loopedDepthConfigAndSlotSafetyEntry
    require_probes: [boundaryKillProbe "looped-depth-config-and-slot-safety:config-finite-hadamard-and-slot-bounds",
                     concurrencyKillProbe "looped-depth-config-and-slot-safety:concurrent-8thread-slot-and-slab-storm",
                     goalAttackProbe "looped-depth-config-and-slot-safety:goal:four-pass-watermark-escalation-and-slot-corner",
                     goalAttackProbe "looped-depth-config-and-slot-safety:goal:zero-slot-collision-or-invalid-looped-config",
                     backwardRefuteProbe "looped-depth-config-and-slot-safety:attack:negative-hadamard-or-nonfinite-omega-admit"]
  bind: jsonProtoCodecContractSafetyProtocol entry: jsonProtoCodecContractSafetyEntry
    require_probes: [boundaryKillProbe "json-proto-codec-contract-safety:scalars-enums-lists-extend-and-compose",
                     concurrencyKillProbe "json-proto-codec-contract-safety:concurrent-8thread-decode-and-fault-storm",
                     goalAttackProbe "json-proto-codec-contract-safety:goal:extended-contract-and-override-compose-corner",
                     goalAttackProbe "json-proto-codec-contract-safety:goal:zero-invalid-json-proto-decode-admission",
                     backwardRefuteProbe "json-proto-codec-contract-safety:attack:unknown-slot-or-untyped-list-bypass"]
  bind: hashOpsPrefixAndChecksumSafetyProtocol entry: hashOpsPrefixAndChecksumSafetyEntry
    require_probes: [boundaryKillProbe "hash-ops-prefix-and-checksum-safety:fnv64-prefix-clamp-and-crc32c-bounds",
                     concurrencyKillProbe "hash-ops-prefix-and-checksum-safety:concurrent-8thread-hash-and-crc-storm",
                     goalAttackProbe "hash-ops-prefix-and-checksum-safety:goal:clamped-output-capacity-and-invalid-reject-corner",
                     goalAttackProbe "hash-ops-prefix-and-checksum-safety:goal:zero-prefix-hash-oob-write",
                     backwardRefuteProbe "hash-ops-prefix-and-checksum-safety:attack:prefix-blocks-oob-write-or-negative-offset"]
  bind: planValidatorContractSafetyProtocol entry: planValidatorContractSafetyEntry
    require_probes: [boundaryKillProbe "plan-validator-contract-safety:finite-budget-multiline-jsonl-and-rules",
                     concurrencyKillProbe "plan-validator-contract-safety:concurrent-8thread-validate-and-fault-storm",
                     goalAttackProbe "plan-validator-contract-safety:goal:strict-jsonl-budget-and-contextual-rule-corner",
                     goalAttackProbe "plan-validator-contract-safety:goal:zero-nonfinite-or-multiline-json-bypass",
                     backwardRefuteProbe "plan-validator-contract-safety:attack:nonfinite-budget-or-multiline-json-bypass"]
  bind: ascendDavinciUbCubeRouterSafetyProtocol entry: ascendDavinciUbCubeRouterSafetyEntry
    require_probes: [boundaryKillProbe "ascend-davinci-ub-cube-router-safety:gqa-ping-pong-ub-and-tdp-bounds",
                     concurrencyKillProbe "ascend-davinci-ub-cube-router-safety:concurrent-8thread-dispatch-storm",
                     goalAttackProbe "ascend-davinci-ub-cube-router-safety:goal:ping-pong-cube-and-vector-crossover-corner",
                     goalAttackProbe "ascend-davinci-ub-cube-router-safety:goal:zero-bank-race-or-tdp-ub-overflow",
                     backwardRefuteProbe "ascend-davinci-ub-cube-router-safety:attack:indivisible-gqa-or-ub-tdp-overflow-dispatch"]
  bind: hybridSsmConfigAndSlabSafetyProtocol entry: hybridSsmConfigAndSlabSafetyEntry
    require_probes: [boundaryKillProbe "hybrid-ssm-config-and-slab-safety:alignment-dtype-and-conv-bounds",
                     concurrencyKillProbe "hybrid-ssm-config-and-slab-safety:concurrent-8thread-slab-layout-storm",
                     goalAttackProbe "hybrid-ssm-config-and-slab-safety:goal:aligned-hybrid-slab-and-reject-corner",
                     goalAttackProbe "hybrid-ssm-config-and-slab-safety:goal:zero-unaligned-or-unknown-dtype-slab",
                     backwardRefuteProbe "hybrid-ssm-config-and-slab-safety:attack:unknown-dtype-or-negative-conv-underalloc"]
  bind: headroomOverclockPolicySafetyProtocol entry: headroomOverclockPolicySafetyEntry
    require_probes: [boundaryKillProbe "headroom-overclock-policy-safety:budget-geometry-and-actuator-bounds",
                     concurrencyKillProbe "headroom-overclock-policy-safety:concurrent-8thread-bind-and-actuate-storm",
                     goalAttackProbe "headroom-overclock-policy-safety:goal:squeezed-floor-monotone-actuator-corner",
                     goalAttackProbe "headroom-overclock-policy-safety:goal:zero-budget-overflow-or-invalid-geometry",
                     backwardRefuteProbe "headroom-overclock-policy-safety:attack:over-100-ram-pct-or-negative-geometry-bypass"]
  bind: controlOpsPromptAndBarrierSafetyProtocol entry: controlOpsPromptAndBarrierSafetyEntry
    require_probes: [boundaryKillProbe "control-ops-prompt-and-barrier-safety:prompt-token-barrier-and-cleanup-bounds",
                     concurrencyKillProbe "control-ops-prompt-and-barrier-safety:concurrent-8thread-prompt-and-barrier-storm",
                     goalAttackProbe "control-ops-prompt-and-barrier-safety:goal:nested-barrier-inner-prompt-and-cleanup-corner",
                     goalAttackProbe "control-ops-prompt-and-barrier-safety:goal:zero-cross-barrier-escape-or-double-cleanup",
                     backwardRefuteProbe "control-ops-prompt-and-barrier-safety:attack:cross-barrier-shift-escape-or-double-cleanup"]
}

/-! ## 2. One-Shot C4 CLOS-MOP Contract Suite Across All One Hundred Thirty-Six Live Subsystems -/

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
