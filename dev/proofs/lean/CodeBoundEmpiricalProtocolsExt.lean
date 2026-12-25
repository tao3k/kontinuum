-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Extended Code-Bound Empirical Protocol Suite (`dev/proofs/lean/CodeBoundEmpiricalProtocolsExt.lean`).
--
-- Parallel modular shard of `CodeBoundEmpiricalProtocols.lean` keeping every
-- Lean proof module below 800 LOC and well under single-file elaboration limits.

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.CodeBoundEmpiricalProtocolsExt

open LeanPoo.Functional.EmpiricalRefutation
open LeanPoo.Functional.ObjectContract
open LeanPoo.Object
open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Proof
open Kontinuum.LiveRefutationReceipts

@[instance_reducible] private def conservationBaseSpec : Protocol (Nat × Nat) Bool where
  inv st := st.1 ≤ st.2
  authorized _ _ := True
  transition _ _ st' := st'.1 ≤ st'.2
  step_sound _ _ _ _ _ hTr := hTr

def_code_protocol_suite (Nat × Nat, Bool)
  default_protocol: conservationBaseSpec {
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
  bind: epistemicDyadicTieredUmaProtocol entry: epistemicDyadicTieredUmaEntry
    require_probes: [conformanceProbe "epistemic-dyadic-tiered-uma:quint-loader-check",
                     goalAttackProbe "epistemic-dyadic-tiered-uma:goal:dyadic-prefill-and-uma-slab-corner",
                     goalAttackProbe "epistemic-dyadic-tiered-uma:goal:dyadic-tiered-uma-master-safety",
                     optimizationRefuteProbe "epistemic-dyadic-tiered-uma:attack:epistemic-dyadic-uma-naive-unchunked-and-active-evict"]
  bind: ngramEngramProtocol entry: ngramEngramEntry
    require_probes: [conformanceProbe "ngram-engram:quint-loader-check",
                     goalAttackProbe "ngram-engram:goal:trace-cascade-specificity-corner",
                     goalAttackProbe "ngram-engram:goal:trace-cascade-master-safety",
                     optimizationRefuteProbe "ngram-engram:attack:ngram-engram-naive-unclamped-score-and-short-override"]
  bind: paretoOverlapModelProtocol entry: paretoOverlapModelEntry
    require_probes: [conformanceProbe "pareto-overlap-model:quint-loader-check",
                     goalAttackProbe "pareto-overlap-model:goal:vsync-microquantum-and-slc-corner",
                     goalAttackProbe "pareto-overlap-model:goal:vsync-roofline-master-safety",
                     theoreticalBoundRefuteProbe "pareto-overlap-model:attack:pareto-overlap-naive-serial-and-vsync-overflow"]
  bind: sphericalConeGumbelProtocol entry: sphericalConeGumbelEntry
    require_probes: [conformanceProbe "spherical-cone-gumbel:quint-loader-check",
                     goalAttackProbe "spherical-cone-gumbel:goal:zero-graph-pruning-step-corner",
                     goalAttackProbe "spherical-cone-gumbel:goal:zero-graph-pruning-master-safety",
                     algebraicLawRefuteProbe "spherical-cone-gumbel:attack:spherical-cone-naive-strict-prune-and-unbounded-gumbel"]
  bind: epistemicPrefixFloorTieredDiskProtocol entry: epistemicPrefixFloorTieredDiskEntry
    require_probes: [conformanceProbe "epistemic-prefix-floor-tiered-disk:quint-loader-check",
                     goalAttackProbe "epistemic-prefix-floor-tiered-disk:goal:prefix-floor-and-three-tier-disk-corner",
                     goalAttackProbe "epistemic-prefix-floor-tiered-disk:goal:prefix-floor-three-tier-master-safety",
                     optimizationRefuteProbe "epistemic-prefix-floor-tiered-disk:attack:epistemic-prefix-floor-naive-ceil-and-corrupt-mount"]
  bind: epistemicCausalLookaheadPrefetchProtocol entry: epistemicCausalLookaheadPrefetchEntry
    require_probes: [conformanceProbe "epistemic-causal-lookahead-prefetch:quint-loader-check",
                     goalAttackProbe "epistemic-causal-lookahead-prefetch:goal:streaming-kontslb-and-lookahead-hit-corner",
                     goalAttackProbe "epistemic-causal-lookahead-prefetch:goal:streaming-kontslb-lookahead-master-safety",
                     theoreticalBoundRefuteProbe "epistemic-causal-lookahead-prefetch:attack:epistemic-lookahead-naive-prealloc-and-defeated-promote"]
  bind: epistemicGqlOrgSymbioticProtocol entry: epistemicGqlOrgSymbioticEntry
    require_probes: [conformanceProbe "epistemic-gql-org-symbiotic:quint-loader-check",
                     goalAttackProbe "epistemic-gql-org-symbiotic:goal:folded-tree-symbiotic-enrichment-corner",
                     goalAttackProbe "epistemic-gql-org-symbiotic:goal:folded-tree-symbiotic-master-safety",
                     algebraicLawRefuteProbe "epistemic-gql-org-symbiotic:attack:epistemic-symbiotic-naive-cycle-and-low-auth-override"]
  bind: shermanMorrisonRlsProtocol entry: shermanMorrisonRlsEntry
    require_probes: [conformanceProbe "sherman-morrison-rls:quint-loader-check",
                     goalAttackProbe "sherman-morrison-rls:goal:nonlinear-coupling-collapse-and-discovery-corner",
                     goalAttackProbe "sherman-morrison-rls:goal:nonlinear-coupling-master-safety",
                     algebraicLawRefuteProbe "sherman-morrison-rls:attack:sherman-morrison-naive-unclamped-and-asymmetric-cov"]
  bind: causalAbductionLoopProtocol entry: causalAbductionLoopEntry
    require_probes: [conformanceProbe "causal-abduction-loop:quint-loader-check",
                     goalAttackProbe "causal-abduction-loop:goal:epistemic-causal-cut-and-antichatter-corner",
                     goalAttackProbe "causal-abduction-loop:goal:epistemic-causal-cut-master-safety",
                     optimizationRefuteProbe "causal-abduction-loop:attack:causal-abduction-naive-argmax-and-unsafe-proposal"]
  bind: epistemicGraphQueryEngineProtocol entry: epistemicGraphQueryEngineEntry
    require_probes: [conformanceProbe "epistemic-graph-query-engine:quint-loader-check",
                     goalAttackProbe "epistemic-graph-query-engine:goal:org-contract-dred-and-publish-corner",
                     goalAttackProbe "epistemic-graph-query-engine:goal:org-contract-emmu-kv-master-safety",
                     algebraicLawRefuteProbe "epistemic-graph-query-engine:attack:epistemic-query-naive-unfiltered-reach-and-retracted-cycle"]
  bind: eventDrivenWireGuardProtocol entry: eventDrivenWireGuardEntry
    require_probes: [conformanceProbe "event-driven-wire-guard:quint-loader-check",
                     goalAttackProbe "event-driven-wire-guard:goal:event-driven-wire-guard-hostile-storm-corner",
                     goalAttackProbe "event-driven-wire-guard:goal:event-driven-wire-guard-master-safety",
                     theoreticalBoundRefuteProbe "event-driven-wire-guard:attack:event-driven-wire-guard-naive-backoff-and-dup-storm"]
  bind: semanticSpeechActRouterProtocol entry: semanticSpeechActRouterEntry
    require_probes: [conformanceProbe "semantic-speech-act-router:quint-loader-check",
                     goalAttackProbe "semantic-speech-act-router:goal:symbolic-routing-and-policy-evolution-corner",
                     goalAttackProbe "semantic-speech-act-router:goal:symbolic-routing-and-policy-evolution-master-safety",
                     optimizationRefuteProbe "semantic-speech-act-router:attack:semantic-speech-act-naive-unendorsed-and-unswapped-judge"]
  bind: toolCallCompilerContractSafetyProtocol entry: toolCallCompilerContractSafetyEntry
    require_probes: [boundaryKillProbe "tool-call-compiler-contract-safety:unique-tools-bounded-parallel-and-modes", concurrencyKillProbe "tool-call-compiler-contract-safety:concurrent-8thread-parse-extract-and-fault-storm", goalAttackProbe "tool-call-compiler-contract-safety:goal:parallel-forced-and-fault-corner", goalAttackProbe "tool-call-compiler-contract-safety:goal:zero-duplicate-tool-or-unbounded-parallel-bypass", backwardRefuteProbe "tool-call-compiler-contract-safety:attack:duplicate-tool-or-unbounded-parallel-bypass"]
  bind: kdaStabilityAndReplayGateSafetyProtocol entry: kdaStabilityAndReplayGateSafetyEntry
    require_probes: [boundaryKillProbe "kda-stability-and-replay-gate-safety:clamped-logdiff-600bit-and-anti-cheat-replay", concurrencyKillProbe "kda-stability-and-replay-gate-safety:concurrent-8thread-decay-and-replay-storm", goalAttackProbe "kda-stability-and-replay-gate-safety:goal:extreme-1200bit-decay-and-cheat-rejection-corner", goalAttackProbe "kda-stability-and-replay-gate-safety:goal:zero-frozen-tape-or-positive-logdiff-overflow", backwardRefuteProbe "kda-stability-and-replay-gate-safety:attack:frozen-tape-or-positive-logdiff-overflow-bypass"]
  bind: mlaMoeConfigAndCompressionSafetyProtocol entry: mlaMoeConfigAndCompressionSafetyEntry
    require_probes: [boundaryKillProbe "mla-moe-config-and-compression-safety:strict-dtype-slot-bytes-compression-and-geometry", concurrencyKillProbe "mla-moe-config-and-compression-safety:concurrent-8thread-mla-moe-config-storm", goalAttackProbe "mla-moe-config-and-compression-safety:goal:dsa-sparse-mla-q8-and-moe-routing-corner", goalAttackProbe "mla-moe-config-and-compression-safety:goal:zero-unknown-dtype-or-negative-compression-bypass", backwardRefuteProbe "mla-moe-config-and-compression-safety:attack:unknown-dtype-or-negative-compression-bypass"]
  bind: specPolicyProfileAndRingSafetyProtocol entry: specPolicyProfileAndRingSafetyEntry
    require_probes: [boundaryKillProbe "spec-policy-profile-and-ring-safety:zero-ring-budget-priors-overlay-and-digest", concurrencyKillProbe "spec-policy-profile-and-ring-safety:concurrent-8thread-validate-overlay-and-digest-storm", goalAttackProbe "spec-policy-profile-and-ring-safety:goal:sparse-ssm-ring-budget-and-overlay-corner", goalAttackProbe "spec-policy-profile-and-ring-safety:goal:zero-ring-budget-or-invalid-prior-bypass", backwardRefuteProbe "spec-policy-profile-and-ring-safety:attack:zero-ring-budget-or-invalid-prior-bypass"]
  bind: binaryCursorGgufAndTapeSafetyProtocol entry: binaryCursorGgufAndTapeSafetyEntry
    require_probes: [boundaryKillProbe "binary-cursor-gguf-and-tape-safety:bounded-256b-tape-gguf-cursor-and-parity", concurrencyKillProbe "binary-cursor-gguf-and-tape-safety:concurrent-8thread-tape-pack-and-gguf-scan-storm", goalAttackProbe "binary-cursor-gguf-and-tape-safety:goal:full-12buf-8imm-tape-and-gguf-scan-corner", goalAttackProbe "binary-cursor-gguf-and-tape-safety:goal:zero-oob-tape-or-silent-arg-truncation-bypass", backwardRefuteProbe "binary-cursor-gguf-and-tape-safety:attack:oob-gpu-tape-or-silent-arg-truncation-bypass"]
  bind: regexAstByteRangeAndParserSafetyProtocol entry: regexAstByteRangeAndParserSafetyEntry
    require_probes: [boundaryKillProbe "regex-ast-byte-range-and-parser-safety:byte-range-repeat-cap-and-json-safe-clamping", concurrencyKillProbe "regex-ast-byte-range-and-parser-safety:concurrent-8thread-regex-parse-and-json-storm", goalAttackProbe "regex-ast-byte-range-and-parser-safety:goal:json-safe-clamped-and-bounded-repeat-corner", goalAttackProbe "regex-ast-byte-range-and-parser-safety:goal:zero-json-quote-leak-or-oob-repeat-bypass", backwardRefuteProbe "regex-ast-byte-range-and-parser-safety:attack:json-safe-quote-leak-or-oob-repeat-bypass"]
  bind: tileGeometryPlansAndRecurrentSafetyProtocol entry: tileGeometryPlansAndRecurrentSafetyEntry
    require_probes: [boundaryKillProbe "tile-geometry-plans-and-recurrent-safety:aligned-plans-row-bijection-reg-cap-and-finite-fold", concurrencyKillProbe "tile-geometry-plans-and-recurrent-safety:concurrent-8thread-plan-and-fold-storm", goalAttackProbe "tile-geometry-plans-and-recurrent-safety:goal:aligned-flash-amx-and-recurrent-plan-corner", goalAttackProbe "tile-geometry-plans-and-recurrent-safety:goal:zero-register-spill-or-oob-row-bypass", backwardRefuteProbe "tile-geometry-plans-and-recurrent-safety:attack:register-spill-oob-row-or-nonfinite-fold-bypass"]
  bind: modelProfileDerivationAndPlanSafetyProtocol entry: modelProfileDerivationAndPlanSafetyEntry
    require_probes: [boundaryKillProbe "model-profile-derivation-and-plan-safety:geometry-patch-uniqueness-and-plan-bounds", concurrencyKillProbe "model-profile-derivation-and-plan-safety:concurrent-8thread-profile-and-plan-storm", goalAttackProbe "model-profile-derivation-and-plan-safety:goal:decoupled-ssm-and-bounded-plan-lowering-corner", goalAttackProbe "model-profile-derivation-and-plan-safety:goal:zero-layer-coercion-or-zero-ssm-slot-bypass", backwardRefuteProbe "model-profile-derivation-and-plan-safety:attack:zero-layer-coercion-or-zero-ssm-slot-bypass"]
  bind: concurrencyProfileAndMemoryEnvelopeSafetyProtocol entry: concurrencyProfileAndMemoryEnvelopeSafetyEntry
    require_probes: [boundaryKillProbe "concurrency-profile-and-memory-envelope-safety:schema-patch-watermarks-floor-and-parallel-gate", concurrencyKillProbe "concurrency-profile-and-memory-envelope-safety:concurrent-8thread-patch-and-envelope-storm", goalAttackProbe "concurrency-profile-and-memory-envelope-safety:goal:tight-4g-5g-envelope-and-monotonic-watermark-corner", goalAttackProbe "concurrency-profile-and-memory-envelope-safety:goal:zero-unknown-patch-or-sub-64mb-envelope-bypass", backwardRefuteProbe "concurrency-profile-and-memory-envelope-safety:attack:unknown-patch-slot-or-sub-64mb-envelope-bypass"]
  bind: capabilityMopRegistryAndOverrideSafetyProtocol entry: capabilityMopRegistryAndOverrideSafetyEntry
    require_probes: [boundaryKillProbe "capability-mop-registry-and-override-safety:admissibility-fallback-and-override-bounds", concurrencyKillProbe "capability-mop-registry-and-override-safety:concurrent-8thread-registry-and-override-storm", goalAttackProbe "capability-mop-registry-and-override-safety:goal:registered-materialized-and-scoped-override-corner", goalAttackProbe "capability-mop-registry-and-override-safety:goal:zero-registered-fallback-or-default-provider-bypass", backwardRefuteProbe "capability-mop-registry-and-override-safety:attack:registered-fallback-injection-or-unregistered-provider-bypass"]
  bind: ascentSchedulerWaveFormationAndInvalidationSafetyProtocol entry: ascentSchedulerWaveFormationAndInvalidationSafetyEntry
    require_probes: [boundaryKillProbe "ascent-scheduler-wave-formation-and-invalidation-safety:tx-validation-wave-formation-and-invalidation", concurrencyKillProbe "ascent-scheduler-wave-formation-and-invalidation-safety:concurrent-8thread-update-and-snapshot-storm", goalAttackProbe "ascent-scheduler-wave-formation-and-invalidation-safety:goal:wave-formation-invalidation-and-sla-corner", goalAttackProbe "ascent-scheduler-wave-formation-and-invalidation-safety:goal:zero-invalid-tx-or-blocked-wave-bypass", backwardRefuteProbe "ascent-scheduler-wave-formation-and-invalidation-safety:attack:invalid-tx-or-blocked-wave-bypass"]
  bind: tileMmaWarpGridAndRegisterStreamSafetyProtocol entry: tileMmaWarpGridAndRegisterStreamSafetyEntry
    require_probes: [boundaryKillProbe "tile-mma-warp-grid-and-register-stream-safety:pow2-bijection-split-dual-stores-and-stream-bounds", concurrencyKillProbe "tile-mma-warp-grid-and-register-stream-safety:concurrent-8thread-grid-bijection-and-emit-storm", goalAttackProbe "tile-mma-warp-grid-and-register-stream-safety:goal:pow2-mma-warp-grid-and-split-dual-corner", goalAttackProbe "tile-mma-warp-grid-and-register-stream-safety:goal:zero-non-pow2-warp-or-oob-owner-bypass", backwardRefuteProbe "tile-mma-warp-grid-and-register-stream-safety:attack:non-pow2-warp-odd-split-or-oob-owner-bypass"]
  bind: containerBoundsAndLineageClusterOracleSafetyProtocol entry: containerBoundsAndLineageClusterOracleSafetyEntry
    require_probes: [boundaryKillProbe "container-bounds-and-lineage-cluster-oracle-safety:header-shard-gguf-lcp-cluster-and-flag-bounds", concurrencyKillProbe "container-bounds-and-lineage-cluster-oracle-safety:concurrent-8thread-container-and-lineage-storm", goalAttackProbe "container-bounds-and-lineage-cluster-oracle-safety:goal:container-align-and-cow-lineage-cluster-corner", goalAttackProbe "container-bounds-and-lineage-cluster-oracle-safety:goal:zero-header-wraparound-or-negative-flag-bypass", backwardRefuteProbe "container-bounds-and-lineage-cluster-oracle-safety:attack:header-wraparound-oob-lcp-or-negative-flag-bypass"]
  bind: tileCatalogConfigDomainAndCalibrationSafetyProtocol entry: tileCatalogConfigDomainAndCalibrationSafetyEntry
    require_probes: [boundaryKillProbe "tile-catalog-config-domain-and-calibration-safety:sram-alignment-traversal-calibration-and-seals", concurrencyKillProbe "tile-catalog-config-domain-and-calibration-safety:concurrent-8thread-proto-validation-and-desc-storm", goalAttackProbe "tile-catalog-config-domain-and-calibration-safety:goal:calibrated-sram-and-sealed-bundle-corner", goalAttackProbe "tile-catalog-config-domain-and-calibration-safety:goal:zero-traversal-or-unsealed-catalog-bypass", backwardRefuteProbe "tile-catalog-config-domain-and-calibration-safety:attack:path-traversal-unaligned-sram-or-unsealed-catalog-bypass"]
  bind: stagedJsonWireCodecAndStillRingSafetyProtocol entry: stagedJsonWireCodecAndStillRingSafetyEntry
    require_probes: [boundaryKillProbe "staged-json-wire-codec-and-still-ring-safety:rfc8259-min-fixnum-bounds-and-still-ring-cas", concurrencyKillProbe "staged-json-wire-codec-and-still-ring-safety:concurrent-8thread-encode-and-ring-borrow-storm", goalAttackProbe "staged-json-wire-codec-and-still-ring-safety:goal:rfc8259-staged-encode-and-ring-saturation-corner", goalAttackProbe "staged-json-wire-codec-and-still-ring-safety:goal:zero-buffer-overflow-or-borrow-leak-bypass", backwardRefuteProbe "staged-json-wire-codec-and-still-ring-safety:attack:negative-offset-min-fixnum-or-ring-overflow-bypass"]
  bind: epistemicDirectMountFanoutProtocol entry: epistemicDirectMountFanoutEntry
    require_probes: [conformanceProbe "epistemic-direct-mount-fanout:quint-loader-check",
                     goalAttackProbe "epistemic-direct-mount-fanout:goal:direct-live-fused-mount-and-fanout-corner",
                     goalAttackProbe "epistemic-direct-mount-fanout:goal:direct-live-fused-mount-master-safety",
                     optimizationRefuteProbe "epistemic-direct-mount-fanout:attack:epistemic-direct-mount-naive-unbacked-and-dirty-reuse"]
  bind: transformAlgebraProtocol entry: transformAlgebraEntry
    require_probes: [conformanceProbe "transform-algebra:quint-loader-check",
                     goalAttackProbe "transform-algebra:goal:tile-geometry-algebra-check-corner",
                     goalAttackProbe "transform-algebra:goal:tile-geometry-algebra-master-safety",
                     algebraicLawRefuteProbe "transform-algebra:attack:transform-algebra-naive-commutative-scale-bias"]
  bind: epistemicCausalWorldBridgeProtocol entry: epistemicCausalWorldBridgeEntry
    require_probes: [conformanceProbe "epistemic-causal-world-bridge:quint-loader-check",
                     goalAttackProbe "epistemic-causal-world-bridge:goal:lineage-long-horizon-evolution-corner",
                     goalAttackProbe "epistemic-causal-world-bridge:goal:lineage-long-horizon-evolution-master-safety",
                     optimizationRefuteProbe "epistemic-causal-world-bridge:attack:epistemic-causal-bridge-naive-low-authority-override"]
  bind: tensorOpsProtocol entry: tensorOpsEntry
    require_probes: [conformanceProbe "tensor-ops:quint-loader-check",
                     goalAttackProbe "tensor-ops:goal:gdn-algebraic-cartridge-regime-and-order-corner",
                     goalAttackProbe "tensor-ops:goal:gdn-algebraic-cartridge-master-safety",
                     theoreticalBoundRefuteProbe "tensor-ops:attack:tensor-ops-naive-unfused-and-nan-argmax"]
  bind: epistemicMultiStratumCompositionProtocol entry: epistemicMultiStratumCompositionEntry
    require_probes: [conformanceProbe "epistemic-multi-stratum-composition:quint-loader-check",
                     goalAttackProbe "epistemic-multi-stratum-composition:goal:multi-stratum-virtual-emmu-kv-composition-corner",
                     goalAttackProbe "epistemic-multi-stratum-composition:goal:multi-stratum-virtual-emmu-kv-composition-master-safety",
                     optimizationRefuteProbe "epistemic-multi-stratum-composition:attack:epistemic-multi-stratum-naive-raw-concat-and-stale-cone"]
  bind: epistemicRadixBatchTenantProtocol entry: epistemicRadixBatchTenantEntry
    require_probes: [conformanceProbe "epistemic-radix-batch-tenant:quint-loader-check",
                     goalAttackProbe "epistemic-radix-batch-tenant:goal:radix-prefix-batch-and-multitenant-isolation-corner",
                     goalAttackProbe "epistemic-radix-batch-tenant:goal:radix-prefix-batch-and-multitenant-master-safety",
                     theoreticalBoundRefuteProbe "epistemic-radix-batch-tenant:attack:epistemic-radix-batch-naive-arrival-and-cross-tenant"]
  bind: contextAlgebraIrProtocol entry: contextAlgebraIrEntry
    require_probes: [conformanceProbe "context-algebra-ir:quint-loader-check",
                     goalAttackProbe "context-algebra-ir:goal:structural-kv-hit-and-pyramidal-residency-corner",
                     goalAttackProbe "context-algebra-ir:goal:structural-kv-hit-and-pyramidal-residency-master-safety",
                     algebraicLawRefuteProbe "context-algebra-ir:attack:context-algebra-ir-naive-noncommutative-sibling"]
  bind: simdKernelsProtocol entry: simdKernelsEntry
    require_probes: [conformanceProbe "simd-kernels:quint-loader-check",
                     goalAttackProbe "simd-kernels:goal:cpu-simd-frontier-quant-unpack-corner",
                     goalAttackProbe "simd-kernels:goal:cpu-simd-frontier-quant-master-safety",
                     theoreticalBoundRefuteProbe "simd-kernels:attack:simd-kernels-naive-unpacked-quant-and-stride"]
  bind: thinkDeductionProtocol entry: thinkDeductionEntry
    require_probes: [conformanceProbe "think-deduction:quint-loader-check",
                     goalAttackProbe "think-deduction:goal:bitemporal-rewind-saga-corner",
                     goalAttackProbe "think-deduction:goal:bitemporal-rewind-saga-master-safety",
                     optimizationRefuteProbe "think-deduction:attack:think-deduction-naive-early-close-and-uncertified"]
  bind: certifiedEnvelopeSyncProtocol entry: certifiedEnvelopeSyncEntry
    require_probes: [conformanceProbe "certified-envelope-sync:quint-loader-check",
                     goalAttackProbe "certified-envelope-sync:goal:incremental-envelope-dual-sensor-corner",
                     goalAttackProbe "certified-envelope-sync:goal:incremental-envelope-dual-sensor-master-safety",
                     theoreticalBoundRefuteProbe "certified-envelope-sync:attack:certified-envelope-sync-naive-overwrite-and-partial-tail"]
  bind: certifiedMimoSplitkPlanProtocol entry: certifiedMimoSplitkPlanEntry
    require_probes: [conformanceProbe "certified-mimo-splitk-plan:quint-loader-check",
                     goalAttackProbe "certified-mimo-splitk-plan:goal:splitk-collective-certified-super32-corner",
                     goalAttackProbe "certified-mimo-splitk-plan:goal:splitk-collective-certified-super32-master-safety",
                     algebraicLawRefuteProbe "certified-mimo-splitk-plan:attack:certified-mimo-splitk-naive-short-and-unbounded-splits"]
  bind: creditStockProtocol entry: creditStockEntry
    require_probes: [conformanceProbe "credit-stock:quint-loader-check",
                     goalAttackProbe "credit-stock:goal:concurrency-actor-credit-conservation-corner",
                     goalAttackProbe "credit-stock:goal:concurrency-actor-credit-conservation-master-safety",
                     optimizationRefuteProbe "credit-stock:attack:credit-stock-naive-double-release-and-split-brain"]
  bind: dfaCompilerSchemaAndNfaSafetyProtocol entry: dfaCompilerSchemaAndNfaSafetyEntry
    require_probes: [boundaryKillProbe "dfa-compiler-schema-and-nfa-safety:schema-depth-empty-set-bounds-and-byte-ranges", concurrencyKillProbe "dfa-compiler-schema-and-nfa-safety:concurrent-8thread-schema-parse-and-dfa-compile-storm", goalAttackProbe "dfa-compiler-schema-and-nfa-safety:goal:bounded-schema-and-live-dfa-corner", goalAttackProbe "dfa-compiler-schema-and-nfa-safety:goal:zero-empty-enum-or-oob-byte-range-bypass", backwardRefuteProbe "dfa-compiler-schema-and-nfa-safety:attack:empty-enum-negative-length-or-oob-byte-range-bypass"]
  bind: tileLangMultiBackendLoweringSafetyProtocol entry: tileLangMultiBackendLoweringSafetyEntry
    require_probes: [boundaryKillProbe "tile-lang-multi-backend-lowering-safety:five-backend-warp-slot-array-and-stride-bounds", concurrencyKillProbe "tile-lang-multi-backend-lowering-safety:concurrent-8thread-multi-backend-lowering-storm", goalAttackProbe "tile-lang-multi-backend-lowering-safety:goal:five-backend-warp-and-slot-lowering-corner", goalAttackProbe "tile-lang-multi-backend-lowering-safety:goal:zero-negative-slot-or-bad-warp-bypass", backwardRefuteProbe "tile-lang-multi-backend-lowering-safety:attack:negative-slot-zero-local-array-or-nonstring-backend-bypass"]
  bind: dfaCasAndLineageMlaOracleSafetyProtocol entry: dfaCasAndLineageMlaOracleSafetyEntry
    require_probes: [boundaryKillProbe "dfa-cas-and-lineage-mla-oracle-safety:dfa-bounds-cas-zero-leak-smem-flags-and-spans", concurrencyKillProbe "dfa-cas-and-lineage-mla-oracle-safety:concurrent-8thread-dfa-cas-and-mla-oracle-storm", goalAttackProbe "dfa-cas-and-lineage-mla-oracle-safety:goal:cas-zero-leak-and-lineage-mla-smem-corner", goalAttackProbe "dfa-cas-and-lineage-mla-oracle-safety:goal:zero-negative-flag-or-cas-leak-bypass", backwardRefuteProbe "dfa-cas-and-lineage-mla-oracle-safety:attack:negative-flag-negative-pinned-vocab-or-oob-byte-bypass"]
  bind: grammarCatalogConfigDomainSafetyProtocol entry: grammarCatalogConfigDomainSafetyEntry
    require_probes: [boundaryKillProbe "grammar-catalog-config-domain-safety:canonical-ids-lr-ceilings-and-r1-firewall", concurrencyKillProbe "grammar-catalog-config-domain-safety:concurrent-8thread-catalog-validation-and-desc-storm", goalAttackProbe "grammar-catalog-config-domain-safety:goal:bounded-lr-and-promotion-firewall-corner", goalAttackProbe "grammar-catalog-config-domain-safety:goal:zero-traversal-id-or-r1-firewall-bypass", backwardRefuteProbe "grammar-catalog-config-domain-safety:attack:traversal-profile-id-or-unverified-r1-promotion-bypass"]
  bind: closContractProtocolAndBundleSafetyProtocol entry: closContractProtocolAndBundleSafetyEntry
    require_probes: [boundaryKillProbe "clos-contract-protocol-and-bundle-safety:method-combinations-lenses-causal-cone-and-bundles", concurrencyKillProbe "clos-contract-protocol-and-bundle-safety:concurrent-8thread-dispatch-lens-and-bundle-race-storm", goalAttackProbe "clos-contract-protocol-and-bundle-safety:goal:clos-lifecycle-lens-and-bundle-corner", goalAttackProbe "clos-contract-protocol-and-bundle-safety:goal:zero-guard-bypass-or-duplicate-bundle-activation", backwardRefuteProbe "clos-contract-protocol-and-bundle-safety:attack:empty-bundle-id-guard-bypass-or-duplicate-activation"]
  bind: continuationWatchIndexProtocol entry: continuationWatchIndexEntry
    require_probes: [conformanceProbe "continuation-watch-index:quint-loader-check",
                     goalAttackProbe "continuation-watch-index:goal:continuation-epoch-reclamation-watch-corner",
                     goalAttackProbe "continuation-watch-index:goal:continuation-epoch-reclamation-watch-master-safety",
                     optimizationRefuteProbe "continuation-watch-index:attack:continuation-watch-index-naive-opaque-skip-and-empty-retract"]
  bind: dualSlotAsyncPipelineProtocol entry: dualSlotAsyncPipelineEntry
    require_probes: [conformanceProbe "dual-slot-async-pipeline:quint-loader-check",
                     goalAttackProbe "dual-slot-async-pipeline:goal:dual-slot-async-pipeline-overlap-corner",
                     goalAttackProbe "dual-slot-async-pipeline:goal:dual-slot-async-pipeline-master-safety",
                     optimizationRefuteProbe "dual-slot-async-pipeline:attack:dual-slot-async-pipeline-naive-double-gpu-and-torn-pack"]
  bind: onlineContinuationScheduleProtocol entry: onlineContinuationScheduleEntry
    require_probes: [conformanceProbe "online-continuation-schedule:quint-loader-check",
                     goalAttackProbe "online-continuation-schedule:goal:online-continuation-schedule-fairness-corner",
                     goalAttackProbe "online-continuation-schedule:goal:online-continuation-schedule-master-safety",
                     theoreticalBoundRefuteProbe "online-continuation-schedule:attack:online-continuation-schedule-naive-fixed-layout-cost-domination"]
  bind: workloadFeedbackMutatorProtocol entry: workloadFeedbackMutatorEntry
    require_probes: [conformanceProbe "workload-feedback-mutator:quint-loader-check",
                     goalAttackProbe "workload-feedback-mutator:goal:workload-feedback-capacity-champion-corner",
                     goalAttackProbe "workload-feedback-mutator:goal:workload-feedback-capacity-champion-master-safety",
                     algebraicLawRefuteProbe "workload-feedback-mutator:attack:workload-feedback-mutator-naive-commutative-shift-and-floor-breach"]
  bind: computeDagFusionAndAuditCustodySafetyProtocol entry: computeDagFusionAndAuditCustodySafetyEntry
    require_probes: [boundaryKillProbe "compute-dag-fusion-and-audit-custody-safety:fusion-closedness-audit-custody-and-repair-bounds", concurrencyKillProbe "compute-dag-fusion-and-audit-custody-safety:concurrent-8thread-compile-fuse-and-repair-storm", goalAttackProbe "compute-dag-fusion-and-audit-custody-safety:goal:fused-dag-repair-and-audit-custody-corner", goalAttackProbe "compute-dag-fusion-and-audit-custody-safety:goal:zero-audit-downgrade-or-forged-generation-bypass", backwardRefuteProbe "compute-dag-fusion-and-audit-custody-safety:attack:audit0ulp-q8-override-or-forged-generation-bypass"]
  bind: siliconCrucibleHelpersAndCapOpSafetyProtocol entry: siliconCrucibleHelpersAndCapOpSafetyEntry
    require_probes: [boundaryKillProbe "silicon-crucible-helpers-and-cap-op-safety:xorshift-q4-nan-parity-and-32w-cap-op-bounds", concurrencyKillProbe "silicon-crucible-helpers-and-cap-op-safety:concurrent-8thread-xorshift-seed-and-cap-op-storm", goalAttackProbe "silicon-crucible-helpers-and-cap-op-safety:goal:aligned-seed-and-full-cap-op-frame-corner", goalAttackProbe "silicon-crucible-helpers-and-cap-op-safety:goal:zero-nan-drop-or-cap-op-slot-overflow-bypass", backwardRefuteProbe "silicon-crucible-helpers-and-cap-op-safety:attack:nan-parity-drop-or-cap-op-slot-overflow-bypass"]
  bind: loopedDepthPtq1FwhtAndRopeOracleSafetyProtocol entry: loopedDepthPtq1FwhtAndRopeOracleSafetyEntry
    require_probes: [boundaryKillProbe "looped-depth-ptq1-fwht-and-rope-oracle-safety:budgets-ptq1-lut-fwht-mixers-and-partial-rope", concurrencyKillProbe "looped-depth-ptq1-fwht-and-rope-oracle-safety:concurrent-8thread-ptq1-fwht-and-rope-storm", goalAttackProbe "looped-depth-ptq1-fwht-and-rope-oracle-safety:goal:looped-3pass-ptq1-fwht-and-rope-corner", goalAttackProbe "looped-depth-ptq1-fwht-and-rope-oracle-safety:goal:zero-negative-budget-or-nan-ptq1-bypass", backwardRefuteProbe "looped-depth-ptq1-fwht-and-rope-oracle-safety:attack:negative-budget-nan-ptq1-or-invalid-rope-bypass"]
  bind: modelGraphContractAndMopAdmissibilitySafetyProtocol entry: modelGraphContractAndMopAdmissibilitySafetyEntry
    require_probes: [boundaryKillProbe "model-graph-contract-and-mop-admissibility-safety:closed-enums-softcap-tokens-gdn-and-ple", concurrencyKillProbe "model-graph-contract-and-mop-admissibility-safety:concurrent-8thread-mop-admissibility-storm", goalAttackProbe "model-graph-contract-and-mop-admissibility-safety:goal:divisible-gdn-and-closed-enum-profile-corner", goalAttackProbe "model-graph-contract-and-mop-admissibility-safety:goal:zero-bogus-mode-or-indivisible-gdn-bypass", backwardRefuteProbe "model-graph-contract-and-mop-admissibility-safety:attack:bogus-mode-negative-softcap-or-indivisible-gdn-bypass"]
  bind: stagedCodecPlanAndSlotContractSafetyProtocol entry: stagedCodecPlanAndSlotContractSafetyEntry
    require_probes: [boundaryKillProbe "staged-codec-plan-and-slot-contract-safety:slot-kinds-nonempty-ids-and-plan-structure", concurrencyKillProbe "staged-codec-plan-and-slot-contract-safety:concurrent-8thread-plan-and-slot-validation-storm", goalAttackProbe "staged-codec-plan-and-slot-contract-safety:goal:multi-hole-staged-plan-and-slot-corner", goalAttackProbe "staged-codec-plan-and-slot-contract-safety:goal:zero-empty-codec-id-or-slice-mismatch-bypass", backwardRefuteProbe "staged-codec-plan-and-slot-contract-safety:attack:empty-codec-id-slice-mismatch-or-oob-hole-bypass"]
  bind: graphIrFrontierFusionAndAdmissionSafetyProtocol entry: graphIrFrontierFusionAndAdmissionSafetyEntry
    require_probes: [boundaryKillProbe "graph-ir-frontier-fusion-and-admission-safety:arch-enum-repair-fusion-and-c-abi-bounds", concurrencyKillProbe "graph-ir-frontier-fusion-and-admission-safety:concurrent-8thread-repair-fusion-and-admission-storm", goalAttackProbe "graph-ir-frontier-fusion-and-admission-safety:goal:fused-frontier-repair-and-c-abi-corner", goalAttackProbe "graph-ir-frontier-fusion-and-admission-safety:goal:zero-unknown-arch-or-unverified-c-abi-bypass", backwardRefuteProbe "graph-ir-frontier-fusion-and-admission-safety:attack:unknown-arch-negative-batch-or-unverified-c-abi-bypass"]
  bind: substrateArenaRingAndModelBoundarySafetyProtocol entry: substrateArenaRingAndModelBoundarySafetyEntry
    require_probes: [boundaryKillProbe "substrate-arena-ring-and-model-boundary-safety:arena-slab-ring-geometry-and-bench-bounds", concurrencyKillProbe "substrate-arena-ring-and-model-boundary-safety:concurrent-8thread-mock-substrate-dispatch-storm", goalAttackProbe "substrate-arena-ring-and-model-boundary-safety:goal:substrate-cow-ring-and-decode-corner", goalAttackProbe "substrate-arena-ring-and-model-boundary-safety:goal:zero-invalid-geometry-or-zero-ops-div0-bypass", backwardRefuteProbe "substrate-arena-ring-and-model-boundary-safety:attack:invalid-geometry-negative-slab-or-zero-ops-bench-bypass"]
  bind: specBatchPackShardAndPlasOracleSafetyProtocol entry: specBatchPackShardAndPlasOracleSafetyEntry
    require_probes: [boundaryKillProbe "spec-batch-pack-shard-and-plas-oracle-safety:pack-lcp-bpe-shard-gguf-plas-dtype-and-mask-bounds", concurrencyKillProbe "spec-batch-pack-shard-and-plas-oracle-safety:concurrent-8thread-spec-batch-and-plas-oracle-storm", goalAttackProbe "spec-batch-pack-shard-and-plas-oracle-safety:goal:coalesced-pack-bpe-and-plas-oracle-corner", goalAttackProbe "spec-batch-pack-shard-and-plas-oracle-safety:goal:zero-nul-shard-or-negative-stride-bypass", backwardRefuteProbe "spec-batch-pack-shard-and-plas-oracle-safety:attack:negative-stride-nul-shard-or-negative-plas-budget-bypass"]
  bind: modelGraphFamilyCatalogAndAdmissibilitySafetyProtocol entry: modelGraphFamilyCatalogAndAdmissibilitySafetyEntry
    require_probes: [boundaryKillProbe "model-graph-family-catalog-and-admissibility-safety:arch-id-admissibility-scoped-override-and-registry", concurrencyKillProbe "model-graph-family-catalog-and-admissibility-safety:concurrent-8thread-family-register-resolve-storm", goalAttackProbe "model-graph-family-catalog-and-admissibility-safety:goal:registered-and-scoped-override-family-corner", goalAttackProbe "model-graph-family-catalog-and-admissibility-safety:goal:zero-ghost-arch-or-inadmissible-proto-bypass", backwardRefuteProbe "model-graph-family-catalog-and-admissibility-safety:attack:empty-arch-ghost-reg-or-inadmissible-proto-bypass"]
  bind: gpuCrucibleCapabilityAndRaiiScopeSafetyProtocol entry: gpuCrucibleCapabilityAndRaiiScopeSafetyEntry
    require_probes: [boundaryKillProbe "gpu-crucible-capability-and-raii-scope-safety:sentinel-id-dedup-raii-xfer-and-dispatch-bounds", concurrencyKillProbe "gpu-crucible-capability-and-raii-scope-safety:concurrent-8thread-raii-scope-and-capability-storm", goalAttackProbe "gpu-crucible-capability-and-raii-scope-safety:goal:scoped-raii-alloc-dedup-and-unwind-corner", goalAttackProbe "gpu-crucible-capability-and-raii-scope-safety:goal:zero-double-free-or-oob-gpu-xfer-bypass", backwardRefuteProbe "gpu-crucible-capability-and-raii-scope-safety:attack:duplicate-scope-double-free-oob-xfer-or-short-dispatch-bypass"]
  bind: stratumAscentEngineFixpointAndGuardSafetyProtocol entry: stratumAscentEngineFixpointAndGuardSafetyEntry
    require_probes: [boundaryKillProbe "stratum-ascent-engine-fixpoint-and-guard-safety:cycle-invalidation-pic-dedup-and-epoch-bounds", concurrencyKillProbe "stratum-ascent-engine-fixpoint-and-guard-safety:concurrent-8thread-analyze-and-memo-reset-storm", goalAttackProbe "stratum-ascent-engine-fixpoint-and-guard-safety:goal:ascent-fixpoint-pic-and-epoch-memo-corner", goalAttackProbe "stratum-ascent-engine-fixpoint-and-guard-safety:goal:zero-stale-memo-hit-or-negative-spine-bypass", backwardRefuteProbe "stratum-ascent-engine-fixpoint-and-guard-safety:attack:stale-post-reset-memo-or-negative-spine-hash-bypass"]
  bind: tileCrucibleWaveScheduleSolverSafetyProtocol entry: tileCrucibleWaveScheduleSolverSafetyEntry
    require_probes: [boundaryKillProbe "tile-crucible-wave-schedule-solver-safety:dps-ranges-slc-relay-codebook-failover-and-dvfs-bounds", concurrencyKillProbe "tile-crucible-wave-schedule-solver-safety:concurrent-8thread-wave-solver-and-failover-storm", goalAttackProbe "tile-crucible-wave-schedule-solver-safety:goal:dps-disjoint-slc-spill-and-failover-witness-corner", goalAttackProbe "tile-crucible-wave-schedule-solver-safety:goal:zero-negative-sram-nan-or-spoofed-failover-bypass", backwardRefuteProbe "tile-crucible-wave-schedule-solver-safety:attack:negative-sram-nan-dimension-or-spoofed-failover-bypass"]
  bind: tokenizerAndTernaryOracleBoundarySafetyProtocol entry: tokenizerAndTernaryOracleBoundarySafetyEntry
    require_probes: [boundaryKillProbe "tokenizer-and-ternary-oracle-boundary-safety:bpe-utf8-specials-q2t-ptq1-ssm-and-cuda-bounds", concurrencyKillProbe "tokenizer-and-ternary-oracle-boundary-safety:concurrent-8thread-bpe-q2t-and-ssm-oracle-storm", goalAttackProbe "tokenizer-and-ternary-oracle-boundary-safety:goal:bpe-utf8-q2t-repack-and-ssm-slab-corner", goalAttackProbe "tokenizer-and-ternary-oracle-boundary-safety:goal:zero-oob-ptq1-or-negative-cuda-flags-bypass", backwardRefuteProbe "tokenizer-and-ternary-oracle-boundary-safety:attack:oob-ptq1-trit-negative-ssm-or-negative-cuda-flags-bypass"]
  bind: inferenceProfileRecordContractAndDecodeSafetyProtocol entry: inferenceProfileRecordContractAndDecodeSafetyEntry
    require_probes: [boundaryKillProbe "inference-profile-record-contract-and-decode-safety:kdt-rule-validity-pack-u32-codes-and-fnv64-bounds", concurrencyKillProbe "inference-profile-record-contract-and-decode-safety:concurrent-8thread-kdt-pack-and-digest-storm", goalAttackProbe "inference-profile-record-contract-and-decode-safety:goal:packed-kdt-rules-and-nonzero-fnv64-digest-corner", goalAttackProbe "inference-profile-record-contract-and-decode-safety:goal:zero-inverted-kdt-bounds-or-negative-sram-digest-bypass", backwardRefuteProbe "inference-profile-record-contract-and-decode-safety:attack:inverted-kdt-bounds-negative-slot-or-empty-name-bypass"]
  bind: byteCodecEndianVarintAndBoundsSafetyProtocol entry: byteCodecEndianVarintAndBoundsSafetyEntry
    require_probes: [boundaryKillProbe "byte-codec-endian-varint-and-bounds-safety:utf8-rfc3629-hex-slice-fnv32-index-and-bpe-bounds", concurrencyKillProbe "byte-codec-endian-varint-and-bounds-safety:concurrent-8thread-utf8-hex-index-and-bpe-storm", goalAttackProbe "byte-codec-endian-varint-and-bounds-safety:goal:rfc3629-utf8-hex-still-index-and-bpe-heap-corner", goalAttackProbe "byte-codec-endian-varint-and-bounds-safety:goal:zero-overlong-utf8-or-oob-slice-write-bypass", backwardRefuteProbe "byte-codec-endian-varint-and-bounds-safety:attack:overlong-utf8-surrogate-or-oob-hex-write-bypass"]
  bind: epistemicCollapseContinuumSafetyProtocol entry: epistemicCollapseContinuumSafetyEntry
    require_probes: [boundaryKillProbe "epistemic-collapse-continuum-safety:dpi-fano-waterfill-l0-and-holedag-bounds", concurrencyKillProbe "epistemic-collapse-continuum-safety:concurrent-8thread-shannon-waterfill-and-gate-storm", goalAttackProbe "epistemic-collapse-continuum-safety:goal:shannon-dpi-waterfill-and-silent-zero-gate-corner", goalAttackProbe "epistemic-collapse-continuum-safety:goal:zero-slot-stuffing-fano-truncation-or-logz-drift-bypass", backwardRefuteProbe "epistemic-collapse-continuum-safety:attack:zero-gain-slot-stuffing-fano-truncation-or-logz-drift-bypass"]
  bind: depthExitWaterfillContinuumSafetyProtocol entry: depthExitWaterfillContinuumSafetyEntry
    require_probes: [boundaryKillProbe "depth-exit-waterfill-continuum-safety:lipschitz-depth-exit-waterfill-jvca-and-dred-bounds", concurrencyKillProbe "depth-exit-waterfill-continuum-safety:concurrent-8thread-depth-exit-and-dred-storm", goalAttackProbe "depth-exit-waterfill-continuum-safety:goal:certified-depth-exit-and-zero-recompute-resume-corner", goalAttackProbe "depth-exit-waterfill-continuum-safety:goal:zero-lipschitz-bypass-or-dred-stale-bleed", backwardRefuteProbe "depth-exit-waterfill-continuum-safety:attack:uncertified-lipschitz-depth-exit-and-dred-stale-bleed"]
  bind: contractDecoderObjectsAndDfaStateSafetyProtocol entry: contractDecoderObjectsAndDfaStateSafetyEntry
    require_probes: [boundaryKillProbe "contract-decoder-objects-and-dfa-state-safety:plan-poo-lr-mask-projection-and-rollback-bounds", concurrencyKillProbe "contract-decoder-objects-and-dfa-state-safety:concurrent-8thread-parse-project-and-validate-storm", goalAttackProbe "contract-decoder-objects-and-dfa-state-safety:goal:contract-decoder-lr-mask-and-dependent-plan-corner", goalAttackProbe "contract-decoder-objects-and-dfa-state-safety:goal:zero-empty-step-or-budget-overflow-bypass", backwardRefuteProbe "contract-decoder-objects-and-dfa-state-safety:attack:empty-step-duplicate-name-or-budget-overflow-bypass"]
  bind: tileCrucibleWaveBoundaryAndDriftSafetyProtocol entry: tileCrucibleWaveBoundaryAndDriftSafetyEntry
    require_probes: [boundaryKillProbe "tile-crucible-wave-boundary-and-drift-safety:distortion-cut-edge-epistemic-and-json-bounds", concurrencyKillProbe "tile-crucible-wave-boundary-and-drift-safety:concurrent-8thread-boundary-pricing-and-json-storm", goalAttackProbe "tile-crucible-wave-boundary-and-drift-safety:goal:shannon-boundary-cut-and-epistemic-knee-corner", goalAttackProbe "tile-crucible-wave-boundary-and-drift-safety:goal:zero-nan-spoofed-bool-or-silent-cross-tier-bypass", backwardRefuteProbe "tile-crucible-wave-boundary-and-drift-safety:attack:nan-timing-spoofed-marlin-bool-or-silent-cross-tier-bypass"]
  bind: coreSpecSamplerOracleContractSafetyProtocol entry: coreSpecSamplerOracleContractSafetyEntry
    require_probes: [boundaryKillProbe "core-spec-sampler-oracle-contract-safety:merkle-ngram-tree-splitk-bitset-and-sampler-bounds", concurrencyKillProbe "core-spec-sampler-oracle-contract-safety:concurrent-8thread-spec-splitk-and-sampler-storm", goalAttackProbe "core-spec-sampler-oracle-contract-safety:goal:spec-tree-splitk-and-deterministic-sampler-corner", goalAttackProbe "core-spec-sampler-oracle-contract-safety:goal:zero-short-mask-jagged-splitk-or-nan-temp-bypass", backwardRefuteProbe "core-spec-sampler-oracle-contract-safety:attack:short-mask-jagged-splitk-or-nan-temperature-bypass"]
  bind: platformProfileCapabilityAndRoutingSafetyProtocol entry: platformProfileCapabilityAndRoutingSafetyEntry
    require_probes: [boundaryKillProbe "platform-profile-capability-and-routing-safety:filter-catalog-overlay-cas-registry-and-validation-bounds", concurrencyKillProbe "platform-profile-capability-and-routing-safety:concurrent-8thread-registry-resolve-and-overlay-storm", goalAttackProbe "platform-profile-capability-and-routing-safety:goal:platform-profile-overlay-and-cas-registry-corner", goalAttackProbe "platform-profile-capability-and-routing-safety:goal:zero-malformed-overlay-or-sram-ceiling-bypass", backwardRefuteProbe "platform-profile-capability-and-routing-safety:attack:malformed-ops-overlay-bad-mixin-or-sram-ceiling-bypass"]
  bind: hostThreadPortCapabilityAndLeaseSafetyProtocol entry: hostThreadPortCapabilityAndLeaseSafetyEntry
    require_probes: [boundaryKillProbe "host-thread-port-capability-and-lease-safety:vthread-lifecycle-mailbox-deny-spawn-and-id-bounds", concurrencyKillProbe "host-thread-port-capability-and-lease-safety:concurrent-8thread-hermetic-vthread-and-mailbox-storm", goalAttackProbe "host-thread-port-capability-and-lease-safety:goal:hermetic-vthread-spawn-mailbox-and-yield-corner", goalAttackProbe "host-thread-port-capability-and-lease-safety:goal:zero-terminal-regression-or-deny-spawn-bypass", backwardRefuteProbe "host-thread-port-capability-and-lease-safety:attack:terminal-state-regression-deny-spawn-or-bad-thunk-bypass"]
  bind: nodecodeValueAndPathRefutationSafetyProtocol entry: nodecodeValueAndPathRefutationSafetyEntry
    require_probes: [boundaryKillProbe "nodecode-value-and-path-refutation-safety:ten-million-scale-free-and-dfa-purity-bounds", concurrencyKillProbe "nodecode-value-and-path-refutation-safety:concurrent-8thread-value-refutation-storm", goalAttackProbe "nodecode-value-and-path-refutation-safety:goal:ten-million-linear-and-tool-coupled-counterexample-rejected-corner", goalAttackProbe "nodecode-value-and-path-refutation-safety:goal:zero-unsound-or-negative-jvca-path-admission", backwardRefuteProbe "nodecode-value-and-path-refutation-safety:attack:admit-10m-linear-residency-breach-and-engine-tool-coupling"]
  bind: contractDecoderDependentRollbackSafetyProtocol entry: contractDecoderDependentRollbackSafetyEntry
    require_probes: [boundaryKillProbe "contract-decoder-dependent-rollback-safety:sql-json-ts-validators-and-rollback-bounds", concurrencyKillProbe "contract-decoder-dependent-rollback-safety:concurrent-8thread-dependent-rollback-storm", goalAttackProbe "contract-decoder-dependent-rollback-safety:goal:dependent-sql-json-ts-rollback-corner", goalAttackProbe "contract-decoder-dependent-rollback-safety:goal:zero-empty-select-or-unknown-stmt-bypass", backwardRefuteProbe "contract-decoder-dependent-rollback-safety:attack:empty-select-negative-invoice-or-unknown-stmt-bypass"]
  bind: tileCrucibleFormalCasGateSafetyProtocol entry: tileCrucibleFormalCasGateSafetyEntry
    require_probes: [boundaryKillProbe "tile-crucible-formal-cas-gate-safety:l1-l2-cas-path-traversal-and-dag-gate-bounds", concurrencyKillProbe "tile-crucible-formal-cas-gate-safety:concurrent-8thread-fingerprint-and-l1-cas-storm", goalAttackProbe "tile-crucible-formal-cas-gate-safety:goal:formal-cas-l1-l2-skip-and-premise-corner", goalAttackProbe "tile-crucible-formal-cas-gate-safety:goal:zero-traversal-duplicate-node-or-empty-proof-bypass", backwardRefuteProbe "tile-crucible-formal-cas-gate-safety:attack:path-traversal-duplicate-node-or-empty-proofs-bypass"]
  bind: coreNumericQuantAndFp8OracleSafetyProtocol entry: coreNumericQuantAndFp8OracleSafetyEntry
    require_probes: [boundaryKillProbe "core-numeric-quant-and-fp8-oracle-safety:rmsnorm-rope-mxfp4-f16-fp8-q8-and-2d-bounds", concurrencyKillProbe "core-numeric-quant-and-fp8-oracle-safety:concurrent-8thread-quant-rope-and-fp8-storm", goalAttackProbe "core-numeric-quant-and-fp8-oracle-safety:goal:core-numeric-quant-and-2d-fp8-oracle-corner", goalAttackProbe "core-numeric-quant-and-fp8-oracle-safety:goal:zero-nan-negative-eps-or-oob-fp8-scale-bypass", backwardRefuteProbe "core-numeric-quant-and-fp8-oracle-safety:attack:nan-logit-negative-eps-or-oob-fp8-scale-bypass"]
  bind: inferenceProfileBundleMopAndPatchSafetyProtocol entry: inferenceProfileBundleMopAndPatchSafetyEntry
    require_probes: [boundaryKillProbe "inference-profile-bundle-mop-and-patch-safety:mop-bundle-compose-lower-and-hotswap-bounds", concurrencyKillProbe "inference-profile-bundle-mop-and-patch-safety:concurrent-8thread-derive-compose-and-patch-storm", goalAttackProbe "inference-profile-bundle-mop-and-patch-safety:goal:profile-bundle-compose-lower-and-hotswap-corner", goalAttackProbe "inference-profile-bundle-mop-and-patch-safety:goal:zero-spoofed-floor-dup-patch-or-unknown-state-bypass", backwardRefuteProbe "inference-profile-bundle-mop-and-patch-safety:attack:spoofed-floor-bool-dup-patch-or-unknown-state-kind-bypass"]
  bind: platformCatalogPortGeometryAndDetSafetyProtocol entry: platformCatalogPortGeometryAndDetSafetyEntry
    require_probes: [boundaryKillProbe "platform-catalog-port-geometry-and-det-safety:backend-format-slot-geometry-digest-and-cap-bounds", concurrencyKillProbe "platform-catalog-port-geometry-and-det-safety:concurrent-8thread-geometry-digest-and-hermetic-storm", goalAttackProbe "platform-catalog-port-geometry-and-det-safety:goal:platform-catalog-geometry-digest-and-det-corner", goalAttackProbe "platform-catalog-port-geometry-and-det-safety:goal:zero-invalid-dtype-oob-det-or-negative-digest-bypass", backwardRefuteProbe "platform-catalog-port-geometry-and-det-safety:attack:invalid-dtype-oob-det-flag-or-negative-digest-bypass"]
  bind: planBytecodeLivenessAndCustodySafetyProtocol entry: planBytecodeLivenessAndCustodySafetyEntry
    require_probes: [boundaryKillProbe "plan-bytecode-liveness-and-custody-safety:sexpr-fusion-liveness-custody-and-wire-bounds", concurrencyKillProbe "plan-bytecode-liveness-and-custody-safety:concurrent-8thread-compile-fuse-and-digest-storm", goalAttackProbe "plan-bytecode-liveness-and-custody-safety:goal:plan-bytecode-fusion-and-audit-0ulp-corner", goalAttackProbe "plan-bytecode-liveness-and-custody-safety:goal:zero-ext-provider-audit-alias-or-neg-param-bypass", backwardRefuteProbe "plan-bytecode-liveness-and-custody-safety:attack:audit-0ulp-ext-provider-alias-or-neg-param-bypass"]
  bind: tileCrucibleCrystallizeEvidenceAndVerdictSafetyProtocol entry: tileCrucibleCrystallizeEvidenceAndVerdictSafetyEntry
    require_probes: [boundaryKillProbe "tile-crucible-crystallize-evidence-and-verdict-safety:mixin-json-transform-cal-and-atomic-write-bounds", concurrencyKillProbe "tile-crucible-crystallize-evidence-and-verdict-safety:concurrent-8thread-crystallize-and-json-storm", goalAttackProbe "tile-crucible-crystallize-evidence-and-verdict-safety:goal:pareto-crystallize-dedup-clamp-and-cal-corner", goalAttackProbe "tile-crucible-crystallize-evidence-and-verdict-safety:goal:zero-unadmitted-report-or-bad-clamp-bypass", backwardRefuteProbe "tile-crucible-crystallize-evidence-and-verdict-safety:attack:unadmitted-report-bad-clamp-or-nonpos-calibration-bypass"]
  bind: frontierTieredAndCudaOracleContractSafetyProtocol entry: frontierTieredAndCudaOracleContractSafetyEntry
    require_probes: [boundaryKillProbe "frontier-tiered-and-cuda-oracle-contract-safety:sha256-mxfp4-fp8-tier3-split8-and-gdn-bounds", concurrencyKillProbe "frontier-tiered-and-cuda-oracle-contract-safety:concurrent-8thread-sha256-tier3-and-mla-storm", goalAttackProbe "frontier-tiered-and-cuda-oracle-contract-safety:goal:tier3-conservation-split8-mla-and-gdn-q8-corner", goalAttackProbe "frontier-tiered-and-cuda-oracle-contract-safety:goal:zero-negative-kv-sign-cancel-or-audit-q8-bypass", backwardRefuteProbe "frontier-tiered-and-cuda-oracle-contract-safety:attack:negative-kv-len-sign-cancelled-gdn-or-zero-mask-audit-bypass"]
  bind: inferenceRuntimeCoreConfigAndKvSafetyProtocol entry: inferenceRuntimeCoreConfigAndKvSafetyEntry
    require_probes: [boundaryKillProbe "inference-runtime-core-config-and-kv-safety:schema-patch-band5-ssm-cap-dispatch-and-wire-bounds", concurrencyKillProbe "inference-runtime-core-config-and-kv-safety:concurrent-8thread-compose-validate-and-pack-storm", goalAttackProbe "inference-runtime-core-config-and-kv-safety:goal:runtime-core-band5-f32-and-spine-cap-corner", goalAttackProbe "inference-runtime-core-config-and-kv-safety:goal:zero-dup-patch-reserved-overflow-or-0ulp-bypass", backwardRefuteProbe "inference-runtime-core-config-and-kv-safety:attack:dup-patch-reserved-ssm-overflow-or-unknown-dtype-bypass"]
  bind: substrateIsaCapsPortCapabilitySafetyProtocol entry: substrateIsaCapsPortCapabilitySafetyEntry
    require_probes: [boundaryKillProbe "substrate-isa-caps-port-capability-safety:signed-manifest-32bit-isa-zero-policy-and-cap-bounds", concurrencyKillProbe "substrate-isa-caps-port-capability-safety:concurrent-8thread-hermetic-isa-cache-and-verify-storm", goalAttackProbe "substrate-isa-caps-port-capability-safety:goal:substrate-isa-signed-manifest-and-hermetic-corner", goalAttackProbe "substrate-isa-caps-port-capability-safety:goal:zero-isa-truncation-forged-manifest-or-policy-bypass", backwardRefuteProbe "substrate-isa-caps-port-capability-safety:attack:isa-truncation-forged-manifest-or-nonzero-policy-bypass"]
  bind: programIrBudgetRollbackAndVerifierSafetyProtocol entry: programIrBudgetRollbackAndVerifierSafetyEntry
    require_probes: [boundaryKillProbe "program-ir-budget-rollback-and-verifier-safety:budget-noeval-rollback-cow-and-verifier-bounds", concurrencyKillProbe "program-ir-budget-rollback-and-verifier-safety:concurrent-8thread-validate-parse-and-verify-storm", goalAttackProbe "program-ir-budget-rollback-and-verifier-safety:goal:program-ir-budget-cow-and-rollback-corner", goalAttackProbe "program-ir-budget-rollback-and-verifier-safety:goal:zero-eval-injection-neg-budget-or-inf-margin-bypass", backwardRefuteProbe "program-ir-budget-rollback-and-verifier-safety:attack:rlvr-eval-injection-neg-budget-or-inf-margin-bypass"]
  bind: tileCrucibleCatalogPersistenceAndRecoverySafetyProtocol entry: tileCrucibleCatalogPersistenceAndRecoverySafetyEntry
    require_probes: [boundaryKillProbe "tile-crucible-catalog-persistence-and-recovery-safety:seal-path-traversal-parity-and-recovery-bounds", concurrencyKillProbe "tile-crucible-catalog-persistence-and-recovery-safety:concurrent-8thread-tamper-verify-and-parity-storm", goalAttackProbe "tile-crucible-catalog-persistence-and-recovery-safety:goal:catalog-persistence-seal-and-hot-recovery-corner", goalAttackProbe "tile-crucible-catalog-persistence-and-recovery-safety:goal:zero-path-traversal-epoch-spoof-or-tamper-bypass", backwardRefuteProbe "tile-crucible-catalog-persistence-and-recovery-safety:attack:manifest-path-traversal-epoch-spoof-or-module-tamper-bypass"]
  bind: modelsSpecTypesAndContractSafetyProtocol entry: modelsSpecTypesAndContractSafetyEntry
    require_probes: [boundaryKillProbe "models-spec-types-and-contract-safety:enum-geometry-arch-config-binding-and-contract-bounds", concurrencyKillProbe "models-spec-types-and-contract-safety:concurrent-8thread-contract-and-config-validation-storm", goalAttackProbe "models-spec-types-and-contract-safety:goal:models-spec-gqa-geometry-and-contract-corner", goalAttackProbe "models-spec-types-and-contract-safety:goal:zero-nonpos-dim-or-nan-eps-contract-bypass", backwardRefuteProbe "models-spec-types-and-contract-safety:attack:zero-dim-empty-name-or-nan-rope-theta-contract-bypass"]
  bind: platformSpecContractsAndLoweringSafetyProtocol entry: platformSpecContractsAndLoweringSafetyEntry
    require_probes: [boundaryKillProbe "platform-spec-contracts-and-lowering-safety:hw-rule-staged-profile-and-concurrency-bounds", concurrencyKillProbe "platform-spec-contracts-and-lowering-safety:concurrent-8thread-platform-lowering-storm", goalAttackProbe "platform-spec-contracts-and-lowering-safety:goal:platform-lowering-sram-ssm-and-dfa-corner", goalAttackProbe "platform-spec-contracts-and-lowering-safety:goal:zero-sram-ssm-overflow-or-audit-false-bypass", backwardRefuteProbe "platform-spec-contracts-and-lowering-safety:attack:sram-ceiling-ssm-ring-overflow-or-audit-0ulp-false-bypass"]
  bind: compilerExecCapabilityContractAndDispatchSafetyProtocol entry: compilerExecCapabilityContractAndDispatchSafetyEntry
    require_probes: [boundaryKillProbe "compiler-exec-capability-contract-and-dispatch-safety:five-slice-constructor-scope-and-domain-bounds", concurrencyKillProbe "compiler-exec-capability-contract-and-dispatch-safety:concurrent-8thread-scoped-five-slice-dispatch-storm", goalAttackProbe "compiler-exec-capability-contract-and-dispatch-safety:goal:compiler-exec-5slice-scope-and-dispatch-corner", goalAttackProbe "compiler-exec-capability-contract-and-dispatch-safety:goal:zero-forged-slice-or-neg-arg-dispatch-bypass", backwardRefuteProbe "compiler-exec-capability-contract-and-dispatch-safety:attack:forged-nonproc-slice-cross-slice-reg-or-neg-arg-bypass"]
  bind: cAbiParserBijectionAndUnparseSafetyProtocol entry: cAbiParserBijectionAndUnparseSafetyEntry
    require_probes: [boundaryKillProbe "c-abi-parser-bijection-and-unparse-safety:phase2-splice-nul-bijection-and-unparse-bounds", concurrencyKillProbe "c-abi-parser-bijection-and-unparse-safety:concurrent-8thread-parse-bijection-and-unparse-storm", goalAttackProbe "c-abi-parser-bijection-and-unparse-safety:goal:c11-msl-cuda-phase2-roundtrip-corner", goalAttackProbe "c-abi-parser-bijection-and-unparse-safety:goal:zero-nul-smuggle-or-failed-artifact-bypass", backwardRefuteProbe "c-abi-parser-bijection-and-unparse-safety:attack:embedded-nul-failed-artifact-or-bad-policy-bypass"]
  bind: orderedEgraphCpsMimoZeroUlpSafetyProtocol entry: orderedEgraphCpsMimoZeroUlpSafetyEntry
    require_probes: [boundaryKillProbe "ordered-egraph-cps-mimo-zero-ulp-safety:affine-egraph-cps-ring-mimo-and-cartridge-bounds", concurrencyKillProbe "ordered-egraph-cps-mimo-zero-ulp-safety:concurrent-8thread-egraph-cps-and-mimo-storm", goalAttackProbe "ordered-egraph-cps-mimo-zero-ulp-safety:goal:zero-ulp-egraph-cps-mimo-and-cartridge-corner", goalAttackProbe "ordered-egraph-cps-mimo-zero-ulp-safety:goal:zero-neg-row-unknown-phase-or-bad-fence-bypass", backwardRefuteProbe "ordered-egraph-cps-mimo-zero-ulp-safety:attack:inverted-interval-neg-mimo-row-or-bogus-phase-bypass"]
  bind: modelsProfileTypesAndContractSafetyProtocol entry: modelsProfileTypesAndContractSafetyEntry
    require_probes: [boundaryKillProbe "models-profile-types-and-contract-safety:enum-profile-id-weight-bindings-and-contract-bounds", concurrencyKillProbe "models-profile-types-and-contract-safety:concurrent-8thread-profile-contract-and-binding-storm", goalAttackProbe "models-profile-types-and-contract-safety:goal:model-profile-contract-and-bindings-corner", goalAttackProbe "models-profile-types-and-contract-safety:goal:zero-empty-profile-id-or-unsafe-pattern-bypass", backwardRefuteProbe "models-profile-types-and-contract-safety:attack:empty-profile-id-empty-bindings-or-traversal-pat-bypass"]
  bind: macosAppleSiliconProfileAndFamilySafetyProtocol entry: macosAppleSiliconProfileAndFamilySafetyEntry
    require_probes: [boundaryKillProbe "macos-apple-silicon-profile-and-family-safety:pro-max-overlays-and-kernel-family-sram-bounds", concurrencyKillProbe "macos-apple-silicon-profile-and-family-safety:concurrent-8thread-profile-and-family-specialize-storm", goalAttackProbe "macos-apple-silicon-profile-and-family-safety:goal:apple-silicon-sram-tile-and-qos-family-corner", goalAttackProbe "macos-apple-silicon-profile-and-family-safety:goal:zero-neg-sram-ceiling-or-bad-qos-bypass", backwardRefuteProbe "macos-apple-silicon-profile-and-family-safety:attack:neg-sram-32k-ceiling-breach-or-bad-qos-tier-bypass"]
  bind: substrateCapabilityContractAndDispatchSafetyProtocol entry: substrateCapabilityContractAndDispatchSafetyEntry
    require_probes: [boundaryKillProbe "substrate-capability-contract-and-dispatch-safety:five-slice-constructor-scope-and-domain-bounds", concurrencyKillProbe "substrate-capability-contract-and-dispatch-safety:concurrent-8thread-scoped-five-slice-dispatch-storm", goalAttackProbe "substrate-capability-contract-and-dispatch-safety:goal:substrate-5slice-scope-and-dispatch-corner", goalAttackProbe "substrate-capability-contract-and-dispatch-safety:goal:zero-forged-slice-or-neg-arg-dispatch-bypass", backwardRefuteProbe "substrate-capability-contract-and-dispatch-safety:attack:forged-nonproc-slice-cross-slice-reg-or-neg-arg-bypass"]
  bind: abiSpecTablesIntegrityAndAudit0ulpSafetyProtocol entry: abiSpecTablesIntegrityAndAudit0ulpSafetyEntry
    require_probes: [boundaryKillProbe "abi-spec-tables-integrity-and-audit-0ulp-safety:dag-ffi-limit-dtype-table-and-0ulp-mask-bounds", concurrencyKillProbe "abi-spec-tables-integrity-and-audit-0ulp-safety:concurrent-8thread-abi-table-lookup-and-mask-storm", goalAttackProbe "abi-spec-tables-integrity-and-audit-0ulp-safety:goal:abi-spec-tables-stride-dtype-and-0ulp-corner", goalAttackProbe "abi-spec-tables-integrity-and-audit-0ulp-safety:goal:zero-dup-bit-stride-drift-or-0ulp-fast-bypass", backwardRefuteProbe "abi-spec-tables-integrity-and-audit-0ulp-safety:attack:dup-flag-bit-stride-drift-or-0ulp-fast-only-bypass"]
  bind: tileDispatchSolverAdmissibilityAndParetoSafetyProtocol entry: tileDispatchSolverAdmissibilityAndParetoSafetyEntry
    require_probes: [boundaryKillProbe "tile-dispatch-solver-admissibility-and-pareto-safety:calibration-dim-sram-vsync-penalty-and-wave-bounds", concurrencyKillProbe "tile-dispatch-solver-admissibility-and-pareto-safety:concurrent-8thread-pareto-solve-and-cache-storm", goalAttackProbe "tile-dispatch-solver-admissibility-and-pareto-safety:goal:tile-dispatch-pareto-vsync-and-cps-wave-corner", goalAttackProbe "tile-dispatch-solver-admissibility-and-pareto-safety:goal:zero-nonpos-dim-nan-cal-or-sram-spill-bypass", backwardRefuteProbe "tile-dispatch-solver-admissibility-and-pareto-safety:attack:nonpos-dim-nan-calibration-or-sram-overflow-bypass"]
  bind: hybridSsmTypesAndScheduleContractSafetyProtocol entry: hybridSsmTypesAndScheduleContractSafetyEntry
    require_probes: [boundaryKillProbe "hybrid-ssm-types-and-schedule-contract-safety:layer-kind-schedule-conv-kernel-and-config-bounds", concurrencyKillProbe "hybrid-ssm-types-and-schedule-contract-safety:concurrent-8thread-hybrid-ssm-type-validation-storm", goalAttackProbe "hybrid-ssm-types-and-schedule-contract-safety:goal:hybrid-ssm-deltanet-schedule-and-type-corner", goalAttackProbe "hybrid-ssm-types-and-schedule-contract-safety:goal:zero-bad-schedule-nonpos-head-or-conv1-bypass", backwardRefuteProbe "hybrid-ssm-types-and-schedule-contract-safety:attack:empty-schedule-invalid-char-or-conv1-bypass"]
  bind: kernelProfileOverlayAndDigestSafetyProtocol entry: kernelProfileOverlayAndDigestSafetyEntry
    require_probes: [boundaryKillProbe "kernel-profile-overlay-and-digest-safety:staged-spec-backend-state-kind-0ulp-and-digest-bounds", concurrencyKillProbe "kernel-profile-overlay-and-digest-safety:concurrent-8thread-kernel-profile-overlay-and-digest-storm", goalAttackProbe "kernel-profile-overlay-and-digest-safety:goal:kernel-profile-overlay-0ulp-latch-and-digest-corner", goalAttackProbe "kernel-profile-overlay-and-digest-safety:goal:zero-bad-backend-sram-neg-or-0ulp-downgrade-bypass", backwardRefuteProbe "kernel-profile-overlay-and-digest-safety:attack:bad-backend-state-kind-out-of-range-or-0ulp-downgrade-bypass"]
  bind: quiescentCatalogCapabilityContractAndDispatchSafetyProtocol entry: quiescentCatalogCapabilityContractAndDispatchSafetyEntry
    require_probes: [boundaryKillProbe "quiescent-catalog-capability-contract-and-dispatch-safety:outcome-receipt-ctor-scope-and-commit-domain-bounds", concurrencyKillProbe "quiescent-catalog-capability-contract-and-dispatch-safety:concurrent-8thread-quiescent-cap-scoped-dispatch-storm", goalAttackProbe "quiescent-catalog-capability-contract-and-dispatch-safety:goal:quiescent-catalog-cap-scoped-commit-and-receipt-corner", goalAttackProbe "quiescent-catalog-capability-contract-and-dispatch-safety:goal:zero-forged-cap-neg-tool-or-jitter-overflow-bypass", backwardRefuteProbe "quiescent-catalog-capability-contract-and-dispatch-safety:attack:unregistered-id-neg-tool-bit-or-jitter-overflow-bypass"]
  bind: gpuDslHygienicLoweringAndAritySafetyProtocol entry: gpuDslHygienicLoweringAndAritySafetyEntry
    require_probes: [boundaryKillProbe "gpu-dsl-hygienic-lowering-and-arity-safety:unit-kind-expr-stmt-barrier-arity-and-macro-bounds", concurrencyKillProbe "gpu-dsl-hygienic-lowering-and-arity-safety:concurrent-8thread-gpu-dsl-validate-and-lower-storm", goalAttackProbe "gpu-dsl-hygienic-lowering-and-arity-safety:goal:gpu-dsl-msl-cuda-arity-and-barrier-corner", goalAttackProbe "gpu-dsl-hygienic-lowering-and-arity-safety:goal:zero-bad-unit-kind-extra-barrier-arg-or-empty-hdr-bypass", backwardRefuteProbe "gpu-dsl-hygienic-lowering-and-arity-safety:attack:bad-unit-kind-extra-barrier-arg-or-zero-dim-bypass"]
  bind: cruciblePlatformBridgeAdaptationAndHotswapSafetyProtocol entry: cruciblePlatformBridgeAdaptationAndHotswapSafetyEntry
    require_probes: [boundaryKillProbe "crucible-platform-bridge-adaptation-and-hotswap-safety:hw-overlay-try-crystallize-iters-and-hotswap-bounds", concurrencyKillProbe "crucible-platform-bridge-adaptation-and-hotswap-safety:concurrent-8thread-crucible-hw-and-receipt-storm", goalAttackProbe "crucible-platform-bridge-adaptation-and-hotswap-safety:goal:crucible-bridge-overlay-and-quiescent-hotswap-corner", goalAttackProbe "crucible-platform-bridge-adaptation-and-hotswap-safety:goal:zero-bad-report-crash-nan-cal-or-jitter-overflow-bypass", backwardRefuteProbe "crucible-platform-bridge-adaptation-and-hotswap-safety:attack:invalid-report-crash-nonpos-iters-or-jitter-overflow-bypass"]
  bind: mtlGraphSessionLineageChunkAndRoleBoundarySafetyProtocol entry: mtlGraphSessionLineageChunkAndRoleBoundarySafetyEntry
    require_probes: [boundaryKillProbe "mtl-graph-session-lineage-chunk-and-role-boundary-safety:session-vec-slot-cap-chunk-slices-and-role-tokens-bounds", concurrencyKillProbe "mtl-graph-session-lineage-chunk-and-role-boundary-safety:concurrent-8thread-session-chunk-and-role-token-storm", goalAttackProbe "mtl-graph-session-lineage-chunk-and-role-boundary-safety:goal:session-lineage-slot-cap-chunk-and-role-boundary-corner", goalAttackProbe "mtl-graph-session-lineage-chunk-and-role-boundary-safety:goal:zero-bad-slot-cap-neg-token-or-nonproc-encoder-bypass", backwardRefuteProbe "mtl-graph-session-lineage-chunk-and-role-boundary-safety:attack:slot-cap-overflow-neg-epoch-or-neg-token-bypass"]
  bind: cudaNvidiaProfileInheritanceAndAudit0ulpSafetyProtocol entry: cudaNvidiaProfileInheritanceAndAudit0ulpSafetyEntry
    require_probes: [boundaryKillProbe "cuda-nvidia-profile-inheritance-and-audit-0ulp-safety:sm89-sm90-hw-staged-inheritance-lookup-and-0ulp-bounds", concurrencyKillProbe "cuda-nvidia-profile-inheritance-and-audit-0ulp-safety:concurrent-8thread-cuda-profile-lookup-and-overlay-storm", goalAttackProbe "cuda-nvidia-profile-inheritance-and-audit-0ulp-safety:goal:cuda-sm89-sm90-inheritance-and-0ulp-overlay-corner", goalAttackProbe "cuda-nvidia-profile-inheritance-and-audit-0ulp-safety:goal:zero-unknown-sm-ring-exceeds-pool-or-unaligned-specs-bypass", backwardRefuteProbe "cuda-nvidia-profile-inheritance-and-audit-0ulp-safety:attack:unknown-cuda-target-ssm-ring-overflow-or-non-cuda-hw-bypass"]
  bind: hostConsolePortHermeticCasAndCapabilitySafetyProtocol entry: hostConsolePortHermeticCasAndCapabilitySafetyEntry
    require_probes: [boundaryKillProbe "host-console-port-hermetic-cas-and-capability-safety:ctor-hermetic-cas-stdin-nesting-and-scope-bounds", concurrencyKillProbe "host-console-port-hermetic-cas-and-capability-safety:concurrent-8thread-hermetic-cas-emit-and-stdin-storm", goalAttackProbe "host-console-port-hermetic-cas-and-capability-safety:goal:host-console-nested-hermetic-cas-and-stdin-eof-corner", goalAttackProbe "host-console-port-hermetic-cas-and-capability-safety:goal:zero-unregistered-id-nonproc-handler-or-posix-hermetic-bypass", backwardRefuteProbe "host-console-port-hermetic-cas-and-capability-safety:attack:unregistered-console-id-nonproc-handler-or-bad-stdin-bypass"]
  bind: cTreeCstLexicalGuardAndUnparserSafetyProtocol entry: cTreeCstLexicalGuardAndUnparserSafetyEntry
    require_probes: [boundaryKillProbe "c-tree-cst-lexical-guard-and-unparser-safety:lexical-comment-dim-attr-prec-and-unparser-bounds", concurrencyKillProbe "c-tree-cst-lexical-guard-and-unparser-safety:concurrent-8thread-cst-build-and-unparse-storm", goalAttackProbe "c-tree-cst-lexical-guard-and-unparser-safety:goal:c-tree-2d-dim-attr-and-paren-hazard-corner", goalAttackProbe "c-tree-cst-lexical-guard-and-unparser-safety:goal:zero-unclosed-comment-zero-dim-or-neg-attr-bypass", backwardRefuteProbe "c-tree-cst-lexical-guard-and-unparser-safety:attack:unclosed-comment-zero-dim-or-neg-attr-bypass"]
  bind: hardwareCalibrationSealIntegrityAndProfileBindSafetyProtocol entry: hardwareCalibrationSealIntegrityAndProfileBindSafetyEntry
    require_probes: [boundaryKillProbe "hardware-calibration-seal-integrity-and-profile-bind-safety:capture-seal-overlay-reload-and-require-hw-bounds", concurrencyKillProbe "hardware-calibration-seal-integrity-and-profile-bind-safety:concurrent-8thread-seal-verify-and-json-reload-storm", goalAttackProbe "hardware-calibration-seal-integrity-and-profile-bind-safety:goal:hardware-calibration-6wave-3tier-seal-and-require-hw-corner", goalAttackProbe "hardware-calibration-seal-integrity-and-profile-bind-safety:goal:zero-tampered-overlay-seal-or-offline-require-hw-bypass", backwardRefuteProbe "hardware-calibration-seal-integrity-and-profile-bind-safety:attack:tampered-overlay-seal-or-offline-require-hw-bypass"]
  bind: specCoexecAndLoopedOraclesDomainAndInvolutionSafetyProtocol entry: specCoexecAndLoopedOraclesDomainAndInvolutionSafetyEntry
    require_probes: [boundaryKillProbe "spec-coexec-and-looped-oracles-domain-and-involution-safety:argmax-compact-fwht-loopcd-and-coexec-bounds", concurrencyKillProbe "spec-coexec-and-looped-oracles-domain-and-involution-safety:concurrent-8thread-fwht-loopcd-and-coexec-wave-storm", goalAttackProbe "spec-coexec-and-looped-oracles-domain-and-involution-safety:goal:spec-coexec-fwht-looped-cd-and-unsat-corner", goalAttackProbe "spec-coexec-and-looped-oracles-domain-and-involution-safety:goal:zero-non-pow2-fwht-zero-hidden-or-zero-tpb-bypass", backwardRefuteProbe "spec-coexec-and-looped-oracles-domain-and-involution-safety:attack:non-pow2-fwht-zero-hidden-or-zero-tpb-bypass"]
  bind: workloadPresetsPooInheritanceAndEnvelopeSafetyProtocol entry: workloadPresetsPooInheritanceAndEnvelopeSafetyEntry
    require_probes: [boundaryKillProbe "workload-presets-poo-inheritance-and-envelope-safety:catalog-inheritance-serving-envelope-and-bundle-bounds", concurrencyKillProbe "workload-presets-poo-inheritance-and-envelope-safety:concurrent-8thread-preset-resolve-and-bundle-json-storm", goalAttackProbe "workload-presets-poo-inheritance-and-envelope-safety:goal:workload-presets-epistemic-annihilation-and-envelope-corner", goalAttackProbe "workload-presets-poo-inheritance-and-envelope-safety:goal:zero-bad-share-pct-zero-slice-or-disabled-thinking-budget-bypass", backwardRefuteProbe "workload-presets-poo-inheritance-and-envelope-safety:attack:bad-share-pct-zero-slice-or-disabled-thinking-budget-bypass"]
  bind: stdContractsTypesFinitenessAndScopeAlgebraSafetyProtocol entry: stdContractsTypesFinitenessAndScopeAlgebraSafetyEntry
    require_probes: [boundaryKillProbe "std-contracts-types-finiteness-and-scope-algebra-safety:finite-real-dtype-record-mix-and-scope-factory-bounds", concurrencyKillProbe "std-contracts-types-finiteness-and-scope-algebra-safety:concurrent-8thread-contract-element-and-scope-factory-storm", goalAttackProbe "std-contracts-types-finiteness-and-scope-algebra-safety:goal:std-contracts-finite-unit-dtype-and-scope-export-corner", goalAttackProbe "std-contracts-types-finiteness-and-scope-algebra-safety:goal:zero-nonfinite-pos-real-oob-unit-or-zero-mop-version-bypass", backwardRefuteProbe "std-contracts-types-finiteness-and-scope-algebra-safety:attack:nonfinite-pos-real-oob-unit-or-zero-mop-version-bypass"]
}

end Kontinuum.CodeBoundEmpiricalProtocolsExt
