-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Second Extended Code-Bound Empirical Protocol Suite (`dev/proofs/lean/CodeBoundEmpiricalProtocolsExtTwo.lean`).
--
-- Parallel modular shard of `CodeBoundEmpiricalProtocolsExt.lean` keeping every
-- Lean proof module below 800 LOC and well under single-file elaboration limits.

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.CodeBoundEmpiricalProtocolsExtTwo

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
  bind: epistemicAsyncSpillRadixPolicyProtocol entry: epistemicAsyncSpillRadixPolicyEntry
    require_probes: [conformanceProbe "epistemic-async-spill-radix-policy:quint-loader-check",
                     goalAttackProbe "epistemic-async-spill-radix-policy:goal:epistemic-async-spill-radix-corner",
                     goalAttackProbe "epistemic-async-spill-radix-policy:goal:epistemic-async-spill-radix-master-safety",
                     optimizationRefuteProbe "epistemic-async-spill-radix-policy:attack:epistemic-async-spill-radix-policy-naive-gpu-handle-and-stale-fence"]
  bind: continuationCoreProtocol entry: continuationCoreEntry
    require_probes: [conformanceProbe "continuation-core:quint-loader-check",
                     goalAttackProbe "continuation-core:goal:continuation-core-frame-reclamation-corner",
                     goalAttackProbe "continuation-core:goal:continuation-core-frame-master-safety",
                     optimizationRefuteProbe "continuation-core:attack:continuation-core-naive-uncloneable-fork-and-opaque-barrier"]
  bind: draftFederationArbiterProtocol entry: draftFederationArbiterEntry
    require_probes: [conformanceProbe "draft-federation-arbiter:quint-loader-check",
                     goalAttackProbe "draft-federation-arbiter:goal:draft-federation-arbiter-mcone-corner",
                     goalAttackProbe "draft-federation-arbiter:goal:draft-federation-arbiter-master-safety",
                     theoreticalBoundRefuteProbe "draft-federation-arbiter:attack:draft-federation-arbiter-naive-length-only-shadowing"]
  bind: stratumGraphKvCoreProtocol entry: stratumGraphKvCoreEntry
    require_probes: [conformanceProbe "stratum-graph-kv-core:quint-loader-check",
                     goalAttackProbe "stratum-graph-kv-core:goal:stratum-graph-kv-core-rebase-corner",
                     goalAttackProbe "stratum-graph-kv-core:goal:stratum-graph-kv-core-master-safety",
                     algebraicLawRefuteProbe "stratum-graph-kv-core:attack:stratum-graph-kv-core-naive-single-hop-rebase-and-spine-evict"]
  bind: epistemicTopologyKvTieredEvictionProtocol entry: epistemicTopologyKvTieredEvictionEntry
    require_probes: [conformanceProbe "epistemic-topology-kv-tiered-eviction:quint-loader-check",
                     goalAttackProbe "epistemic-topology-kv-tiered-eviction:goal:epistemic-topology-kv-tiered-eviction-corner",
                     goalAttackProbe "epistemic-topology-kv-tiered-eviction:goal:epistemic-topology-kv-tiered-eviction-master-safety",
                     optimizationRefuteProbe "epistemic-topology-kv-tiered-eviction:attack:epistemic-topology-kv-tiered-eviction-naive-dense-collapse-and-uncommitted-evict"]
  bind: superstageFusionRewriterProtocol entry: superstageFusionRewriterEntry
    require_probes: [conformanceProbe "superstage-fusion-rewriter:quint-loader-check",
                     goalAttackProbe "superstage-fusion-rewriter:goal:superstage-fusion-rewriter-zero-ulp-corner",
                     goalAttackProbe "superstage-fusion-rewriter:goal:superstage-fusion-rewriter-master-safety",
                     optimizationRefuteProbe "superstage-fusion-rewriter:attack:superstage-fusion-rewriter-naive-aliased-and-live-scratch-fusion"]
  bind: persistentMegakernelMatcherProtocol entry: persistentMegakernelMatcherEntry
    require_probes: [conformanceProbe "persistent-megakernel-matcher:quint-loader-check",
                     goalAttackProbe "persistent-megakernel-matcher:goal:persistent-megakernel-matcher-collapse-corner",
                     goalAttackProbe "persistent-megakernel-matcher:goal:persistent-megakernel-matcher-master-safety",
                     theoreticalBoundRefuteProbe "persistent-megakernel-matcher:attack:persistent-megakernel-matcher-naive-unaligned-and-live-ydown"]
  bind: stratumAscentEngineProtocol entry: stratumAscentEngineEntry
    require_probes: [conformanceProbe "stratum-ascent-engine:quint-loader-check",
                     goalAttackProbe "stratum-ascent-engine:goal:stratum-ascent-engine-fixpoint-corner",
                     goalAttackProbe "stratum-ascent-engine:goal:stratum-ascent-engine-master-safety",
                     optimizationRefuteProbe "stratum-ascent-engine:attack:stratum-ascent-engine-naive-single-hop-invalidation-and-stale-memo"]
  bind: epistemicSlotSlabProtocol entry: epistemicSlotSlabEntry
    require_probes: [conformanceProbe "epistemic-slot-slab:quint-loader-check",
                     goalAttackProbe "epistemic-slot-slab:goal:epistemic-slot-slab-seqlock-corner",
                     goalAttackProbe "epistemic-slot-slab:goal:epistemic-slot-slab-master-safety",
                     algebraicLawRefuteProbe "epistemic-slot-slab:attack:epistemic-slot-slab-naive-stale-cone-and-odd-seqlock"]
  bind: epistemicFrameSchedulerProtocol entry: epistemicFrameSchedulerEntry
    require_probes: [conformanceProbe "epistemic-frame-scheduler:quint-loader-check",
                     goalAttackProbe "epistemic-frame-scheduler:goal:epistemic-frame-scheduler-wave-corner",
                     goalAttackProbe "epistemic-frame-scheduler:goal:epistemic-frame-scheduler-master-safety",
                     theoreticalBoundRefuteProbe "epistemic-frame-scheduler:attack:epistemic-frame-scheduler-naive-overbudget-and-closed-admit"]
  bind: causalSpecTreeProtocol entry: causalSpecTreeEntry
    require_probes: [conformanceProbe "causal-spec-tree:quint-loader-check",
                     goalAttackProbe "causal-spec-tree:goal:causal-spec-tree-commit-corner",
                     goalAttackProbe "causal-spec-tree:goal:causal-spec-tree-master-safety",
                     optimizationRefuteProbe "causal-spec-tree:attack:causal-spec-tree-naive-cycle-and-retract-leak"]
  bind: graphDispatchSpecProtocol entry: graphDispatchSpecEntry
    require_probes: [conformanceProbe "graph-dispatch-spec:quint-loader-check",
                     goalAttackProbe "graph-dispatch-spec:goal:graph-dispatch-spec-custody-corner",
                     goalAttackProbe "graph-dispatch-spec:goal:graph-dispatch-spec-master-safety",
                     optimizationRefuteProbe "graph-dispatch-spec:attack:graph-dispatch-spec-naive-unclamped-batch-and-audit-drop"]
  bind: crossTurnPrefixReloadPolicyProtocol entry: crossTurnPrefixReloadPolicyEntry
    require_probes: [conformanceProbe "cross-turn-prefix-reload-policy:quint-loader-check",
                     goalAttackProbe "cross-turn-prefix-reload-policy:goal:cross-turn-prefix-reload-policy-tier-corner",
                     goalAttackProbe "cross-turn-prefix-reload-policy:goal:cross-turn-prefix-reload-policy-master-safety",
                     optimizationRefuteProbe "cross-turn-prefix-reload-policy:attack:cross-turn-prefix-reload-policy-naive-short-prefix-and-protected-evict"]
  bind: hostUmaProcessLeaseProtocol entry: hostUmaProcessLeaseEntry
    require_probes: [conformanceProbe "host-uma-process-lease:quint-loader-check",
                     goalAttackProbe "host-uma-process-lease:goal:host-uma-process-lease-guard-corner",
                     goalAttackProbe "host-uma-process-lease:goal:host-uma-process-lease-master-safety",
                     theoreticalBoundRefuteProbe "host-uma-process-lease:attack:host-uma-process-lease-naive-lazy-mmap-and-dual-primary"]
  bind: entropyCertificateBridgeProtocol entry: entropyCertificateBridgeEntry
    require_probes: [conformanceProbe "entropy-certificate-bridge:quint-loader-check",
                     goalAttackProbe "entropy-certificate-bridge:goal:entropy-certificate-bridge-morph-corner",
                     goalAttackProbe "entropy-certificate-bridge:goal:entropy-certificate-bridge-master-safety",
                     algebraicLawRefuteProbe "entropy-certificate-bridge:attack:entropy-certificate-bridge-naive-floor-weaken-and-single-wave-relax"]
  bind: thoughtGraphFoldProtocol entry: thoughtGraphFoldEntry
    require_probes: [conformanceProbe "thought-graph-fold:quint-loader-check",
                     goalAttackProbe "thought-graph-fold:goal:thought-graph-fold-span-corner",
                     goalAttackProbe "thought-graph-fold:goal:thought-graph-fold-master-safety",
                     optimizationRefuteProbe "thought-graph-fold:attack:thought-graph-fold-naive-cst-keyword-drift-and-unquoted-split"]
  bind: hostUmaWeightProfileProtocol entry: hostUmaWeightProfileEntry
    require_probes: [conformanceProbe "host-uma-weight-profile:quint-loader-check",
                     goalAttackProbe "host-uma-weight-profile:goal:host-uma-weight-profile-sparse-corner",
                     goalAttackProbe "host-uma-weight-profile:goal:host-uma-weight-profile-master-safety",
                     theoreticalBoundRefuteProbe "host-uma-weight-profile:attack:host-uma-weight-profile-naive-spoof-and-packed-mtl"]
  bind: epistemicMerkleRangeHydrationPolicyProtocol entry: epistemicMerkleRangeHydrationPolicyEntry
    require_probes: [conformanceProbe "epistemic-merkle-range-hydration-policy:quint-loader-check",
                     goalAttackProbe "epistemic-merkle-range-hydration-policy:goal:epistemic-merkle-range-hydration-corner",
                     goalAttackProbe "epistemic-merkle-range-hydration-policy:goal:epistemic-merkle-range-hydration-master-safety",
                     optimizationRefuteProbe "epistemic-merkle-range-hydration-policy:attack:epistemic-merkle-range-hydration-policy-naive-full-read-and-zombie"]
  bind: orgMrrGrapharMerkleIndexProtocol entry: orgMrrGrapharMerkleIndexEntry
    require_probes: [conformanceProbe "org-mrr-graphar-merkle-index:quint-loader-check",
                     goalAttackProbe "org-mrr-graphar-merkle-index:goal:org-mrr-graphar-merkle-index-proof-corner",
                     goalAttackProbe "org-mrr-graphar-merkle-index:goal:org-mrr-graphar-merkle-index-master-safety",
                     algebraicLawRefuteProbe "org-mrr-graphar-merkle-index:attack:org-mrr-graphar-merkle-index-naive-tampered-slice-and-offset-splice"]
  bind: superTopmTopologyProtocol entry: superTopmTopologyEntry
    require_probes: [conformanceProbe "super-topm-topology:quint-loader-check",
                     goalAttackProbe "super-topm-topology:goal:super-topm-topology-split-corner",
                     goalAttackProbe "super-topm-topology:goal:super-topm-topology-master-safety",
                     algebraicLawRefuteProbe "super-topm-topology:attack:super-topm-topology-naive-prefix-and-misaligned-v4"]
  bind: eagleKegThreeCodecProtocol entry: eagleKeg3CodecEntry
    require_probes: [conformanceProbe "eagle-keg3-codec:quint-loader-check",
                     goalAttackProbe "eagle-keg3-codec:goal:eagle-keg3-codec-budget-and-rollout-corner",
                     goalAttackProbe "eagle-keg3-codec:goal:eagle-keg3-codec-master-safety",
                     theoreticalBoundRefuteProbe "eagle-keg3-codec:attack:eagle-keg3-codec-naive-uma-overflow-and-bad-rollout"]
  bind: contextLedgerProtocol entry: contextLedgerEntry
    require_probes: [conformanceProbe "context-ledger:quint-loader-check",
                     goalAttackProbe "context-ledger:goal:context-ledger-proposer-endorser-corner",
                     goalAttackProbe "context-ledger:goal:context-ledger-master-safety",
                     algebraicLawRefuteProbe "context-ledger:attack:context-ledger-naive-assistant-and-gaslight-mutation"]
  bind: exactLmHeadPrunerProtocol entry: exactLmheadPrunerEntry
    require_probes: [conformanceProbe "exact-lmhead-pruner:quint-loader-check",
                     goalAttackProbe "exact-lmhead-pruner:goal:exact-lmhead-pruner-breaker-corner",
                     goalAttackProbe "exact-lmhead-pruner:goal:exact-lmhead-pruner-master-safety",
                     theoreticalBoundRefuteProbe "exact-lmhead-pruner:attack:exact-lmhead-pruner-naive-unbounded-overflow-breaker"]
  bind: contractDecoderDependentFuncsProtocol entry: contractDecoderDependentFuncsEntry
    require_probes: [conformanceProbe "contract-decoder-dependent-funcs:quint-loader-check",
                     goalAttackProbe "contract-decoder-dependent-funcs:goal:contract-decoder-dependent-funcs-rollback-corner",
                     goalAttackProbe "contract-decoder-dependent-funcs:goal:contract-decoder-dependent-funcs-master-safety",
                     optimizationRefuteProbe "contract-decoder-dependent-funcs:attack:contract-decoder-dependent-funcs-naive-cfg-retry-waste"]
  bind: compilerExtensionRegistryAdmissibilityAndTiebreakSafetyProtocol entry: compilerExtensionRegistryAdmissibilityAndTiebreakSafetyEntry
    require_probes: [boundaryKillProbe "compiler-extension-registry-admissibility-and-tiebreak-safety:bounds", concurrencyKillProbe "compiler-extension-registry-admissibility-and-tiebreak-safety:p8-storm", goalAttackProbe "compiler-extension-registry-admissibility-and-tiebreak-safety:goal:amx-det-0ulp-corner", goalAttackProbe "compiler-extension-registry-admissibility-and-tiebreak-safety:goal:zero-dup-id-or-unverified", backwardRefuteProbe "compiler-extension-registry-admissibility-and-tiebreak-safety:attack:dup-id-or-unverified"]
  bind: tileCrucibleLlmFeedbackCasTierAndParserSafetyProtocol entry: tileCrucibleLlmFeedbackCasTierAndParserSafetyEntry
    require_probes: [boundaryKillProbe "tile-crucible-llm-feedback-cas-tier-and-parser-safety:bounds", concurrencyKillProbe "tile-crucible-llm-feedback-cas-tier-and-parser-safety:p8-storm", goalAttackProbe "tile-crucible-llm-feedback-cas-tier-and-parser-safety:goal:mixed-cas-and-blocked-corner", goalAttackProbe "tile-crucible-llm-feedback-cas-tier-and-parser-safety:goal:zero-overcount-or-forged-json", backwardRefuteProbe "tile-crucible-llm-feedback-cas-tier-and-parser-safety:attack:overcount-or-forged-json"]
  bind: qwenModelFamilyPooPrototypesAndGqaInvariantsSafetyProtocol entry: qwenModelFamilyPooPrototypesAndGqaInvariantsSafetyEntry
    require_probes: [boundaryKillProbe "qwen-model-family-poo-prototypes-and-gqa-invariants-safety:bounds", concurrencyKillProbe "qwen-model-family-poo-prototypes-and-gqa-invariants-safety:p8-storm", goalAttackProbe "qwen-model-family-poo-prototypes-and-gqa-invariants-safety:goal:qwen3-8b-gqa-qknorm-corner", goalAttackProbe "qwen-model-family-poo-prototypes-and-gqa-invariants-safety:goal:zero-gqa-or-qknorm-clash", backwardRefuteProbe "qwen-model-family-poo-prototypes-and-gqa-invariants-safety:attack:gqa-or-qknorm-clash"]
  bind: profilesConfigDomainValidationAndAliasResolutionSafetyProtocol entry: profilesConfigDomainValidationAndAliasResolutionSafetyEntry
    require_probes: [boundaryKillProbe "profiles-config-domain-validation-and-alias-resolution-safety:bounds", concurrencyKillProbe "profiles-config-domain-validation-and-alias-resolution-safety:p8-storm", goalAttackProbe "profiles-config-domain-validation-and-alias-resolution-safety:goal:high-jitter-and-alias-corner", goalAttackProbe "profiles-config-domain-validation-and-alias-resolution-safety:goal:zero-budget-or-cyclic-alias", backwardRefuteProbe "profiles-config-domain-validation-and-alias-resolution-safety:attack:budget-or-cyclic-alias"]
  bind: hostEndpointsAndPathsCapabilityConfinementAndBytePortSafetyProtocol entry: hostEndpointsAndPathsCapabilityConfinementAndBytePortSafetyEntry
    require_probes: [boundaryKillProbe "host-endpoints-and-paths-capability-confinement-and-byte-port-safety:bounds", concurrencyKillProbe "host-endpoints-and-paths-capability-confinement-and-byte-port-safety:p8-storm", goalAttackProbe "host-endpoints-and-paths-capability-confinement-and-byte-port-safety:goal:byte-port-grow-seek-corner", goalAttackProbe "host-endpoints-and-paths-capability-confinement-and-byte-port-safety:goal:zero-traversal-or-oob-slice", backwardRefuteProbe "host-endpoints-and-paths-capability-confinement-and-byte-port-safety:attack:traversal-or-oob-slice"]
  bind: compilerGvmCInlineAbiLayoutAndCodeStmtSafetyProtocol entry: compilerGvmCInlineAbiLayoutAndCodeStmtSafetyEntry
    require_probes: [boundaryKillProbe "compiler-gvm-c-inline-abi-layout-and-code-stmt-safety:bounds", concurrencyKillProbe "compiler-gvm-c-inline-abi-layout-and-code-stmt-safety:p8-storm", goalAttackProbe "compiler-gvm-c-inline-abi-layout-and-code-stmt-safety:goal:padded-struct-corner", goalAttackProbe "compiler-gvm-c-inline-abi-layout-and-code-stmt-safety:goal:zero-bad-align-or-dup", backwardRefuteProbe "compiler-gvm-c-inline-abi-layout-and-code-stmt-safety:attack:bad-align-or-dup"]
  bind: tileCrucibleResidencyTierTimingAndBufferSafetyProtocol entry: tileCrucibleResidencyTierTimingAndBufferSafetyEntry
    require_probes: [boundaryKillProbe "tile-crucible-residency-tier-timing-and-buffer-safety:bounds", concurrencyKillProbe "tile-crucible-residency-tier-timing-and-buffer-safety:p8-storm", goalAttackProbe "tile-crucible-residency-tier-timing-and-buffer-safety:goal:packstore-warm-corner", goalAttackProbe "tile-crucible-residency-tier-timing-and-buffer-safety:goal:zero-same-tier-or-leak", backwardRefuteProbe "tile-crucible-residency-tier-timing-and-buffer-safety:attack:same-tier-or-leak"]
  bind: modelsLoopedDepthConfigAndHadamardTypesSafetyProtocol entry: modelsLoopedDepthConfigAndHadamardTypesSafetyEntry
    require_probes: [boundaryKillProbe "models-looped-depth-config-and-hadamard-types-safety:bounds", concurrencyKillProbe "models-looped-depth-config-and-hadamard-types-safety:p8-storm", goalAttackProbe "models-looped-depth-config-and-hadamard-types-safety:goal:qwen38-core-pass-corner", goalAttackProbe "models-looped-depth-config-and-hadamard-types-safety:goal:zero-bad-pass-or-fwht", backwardRefuteProbe "models-looped-depth-config-and-hadamard-types-safety:attack:bad-pass-or-fwht"]
  bind: profilesInferenceGovernanceFloorAndCatalogSafetyProtocol entry: profilesInferenceGovernanceFloorAndCatalogSafetyEntry
    require_probes: [boundaryKillProbe "profiles-inference-governance-floor-and-catalog-safety:bounds", concurrencyKillProbe "profiles-inference-governance-floor-and-catalog-safety:p8-storm", goalAttackProbe "profiles-inference-governance-floor-and-catalog-safety:goal:formal-bounded-corner", goalAttackProbe "profiles-inference-governance-floor-and-catalog-safety:goal:zero-floor-weaken", backwardRefuteProbe "profiles-inference-governance-floor-and-catalog-safety:attack:floor-weaken"]
  bind: hostOsProbePortTelemetryAndBoundsSafetyProtocol entry: hostOsProbePortTelemetryAndBoundsSafetyEntry
    require_probes: [boundaryKillProbe "host-os-probe-port-telemetry-and-bounds-safety:bounds", concurrencyKillProbe "host-os-probe-port-telemetry-and-bounds-safety:p8-storm", goalAttackProbe "host-os-probe-port-telemetry-and-bounds-safety:goal:critical-pressure-corner", goalAttackProbe "host-os-probe-port-telemetry-and-bounds-safety:goal:zero-oob-or-false-free", backwardRefuteProbe "host-os-probe-port-telemetry-and-bounds-safety:attack:oob-or-false-free"]
  bind: compilerCGrammarIrAndRecoveryContractSafetyProtocol entry: compilerCGrammarIrAndRecoveryContractSafetyEntry
    require_probes: [boundaryKillProbe "compiler-c-grammar-ir-and-recovery-contract-safety:bounds", concurrencyKillProbe "compiler-c-grammar-ir-and-recovery-contract-safety:p8-storm", goalAttackProbe "compiler-c-grammar-ir-and-recovery-contract-safety:goal:cuda-msl-dialect-corner", goalAttackProbe "compiler-c-grammar-ir-and-recovery-contract-safety:goal:zero-schema-or-tag-drift", backwardRefuteProbe "compiler-c-grammar-ir-and-recovery-contract-safety:attack:schema-or-tag-drift"]
  bind: tileDescriptorCatalogRangeAndIndexSafetyProtocol entry: tileDescriptorCatalogRangeAndIndexSafetyEntry
    require_probes: [boundaryKillProbe "tile-descriptor-catalog-range-and-index-safety:bounds", concurrencyKillProbe "tile-descriptor-catalog-range-and-index-safety:p8-storm", goalAttackProbe "tile-descriptor-catalog-range-and-index-safety:goal:q4-gpu-and-moe-corner", goalAttackProbe "tile-descriptor-catalog-range-and-index-safety:goal:zero-inverted-batch-win", backwardRefuteProbe "tile-descriptor-catalog-range-and-index-safety:attack:inverted-batch-win"]
  bind: modelsMlaMoeGeometryAndRoutingTypesSafetyProtocol entry: modelsMlaMoeGeometryAndRoutingTypesSafetyEntry
    require_probes: [boundaryKillProbe "models-mla-moe-geometry-and-routing-types-safety:bounds", concurrencyKillProbe "models-mla-moe-geometry-and-routing-types-safety:p8-storm", goalAttackProbe "models-mla-moe-geometry-and-routing-types-safety:goal:dsa-sparse-moe-corner", goalAttackProbe "models-mla-moe-geometry-and-routing-types-safety:goal:zero-odd-rope-or-bad-k", backwardRefuteProbe "models-mla-moe-geometry-and-routing-types-safety:attack:odd-rope-or-bad-k"]
  bind: profilesPlatformsCatalogAndFactorTypesSafetyProtocol entry: profilesPlatformsCatalogAndFactorTypesSafetyEntry
    require_probes: [boundaryKillProbe "profiles-platforms-catalog-and-factor-types-safety:bounds", concurrencyKillProbe "profiles-platforms-catalog-and-factor-types-safety:p8-storm", goalAttackProbe "profiles-platforms-catalog-and-factor-types-safety:goal:verified-platform-corner", goalAttackProbe "profiles-platforms-catalog-and-factor-types-safety:goal:zero-dup-key-or-bad-fac", backwardRefuteProbe "profiles-platforms-catalog-and-factor-types-safety:attack:dup-key-or-bad-fac"]
  bind: stdContractsMemoAndWireDtypeCodecSafetyProtocol entry: stdContractsMemoAndWireDtypeCodecSafetyEntry
    require_probes: [boundaryKillProbe "std-contracts-memo-and-wire-dtype-codec-safety:bounds", concurrencyKillProbe "std-contracts-memo-and-wire-dtype-codec-safety:p8-storm", goalAttackProbe "std-contracts-memo-and-wire-dtype-codec-safety:goal:falsy-memo-and-ptq1-corner", goalAttackProbe "std-contracts-memo-and-wire-dtype-codec-safety:goal:zero-wire-drift-or-miss", backwardRefuteProbe "std-contracts-memo-and-wire-dtype-codec-safety:attack:wire-drift-or-miss"]
  bind: compilerEvolutionTypesAndEnvelopeSafetyProtocol entry: compilerEvolutionTypesAndEnvelopeSafetyEntry
    require_probes: [boundaryKillProbe "compiler-evolution-types-and-envelope-safety:bounds", concurrencyKillProbe "compiler-evolution-types-and-envelope-safety:p8-storm", goalAttackProbe "compiler-evolution-types-and-envelope-safety:goal:marlin-and-fact-corner", goalAttackProbe "compiler-evolution-types-and-envelope-safety:goal:zero-bad-mode-or-route", backwardRefuteProbe "compiler-evolution-types-and-envelope-safety:attack:bad-mode-or-route"]
  bind: kernelSubstrateTypesAndTelemetrySafetyProtocol entry: kernelSubstrateTypesAndTelemetrySafetyEntry
    require_probes: [boundaryKillProbe "kernel-substrate-types-and-telemetry-safety:bounds", concurrencyKillProbe "kernel-substrate-types-and-telemetry-safety:p8-storm", goalAttackProbe "kernel-substrate-types-and-telemetry-safety:goal:metal-topo-and-cow-corner", goalAttackProbe "kernel-substrate-types-and-telemetry-safety:goal:zero-bad-core-or-peak", backwardRefuteProbe "kernel-substrate-types-and-telemetry-safety:attack:bad-core-or-peak"]
  bind: modelsLlamaPrototypesAndGqaSafetyProtocol entry: modelsLlamaPrototypesAndGqaSafetyEntry
    require_probes: [boundaryKillProbe "models-llama-prototypes-and-gqa-safety:bounds", concurrencyKillProbe "models-llama-prototypes-and-gqa-safety:p8-storm", goalAttackProbe "models-llama-prototypes-and-gqa-safety:goal:llama31-8b-gqa-kv-corner", goalAttackProbe "models-llama-prototypes-and-gqa-safety:goal:zero-bad-gqa-or-dtype", backwardRefuteProbe "models-llama-prototypes-and-gqa-safety:attack:bad-gqa-or-dtype"]
  bind: profilesInferenceQwenMoeScheduleSafetyProtocol entry: profilesInferenceQwenMoeScheduleSafetyEntry
    require_probes: [boundaryKillProbe "profiles-inference-qwen-moe-schedule-safety:bounds", concurrencyKillProbe "profiles-inference-qwen-moe-schedule-safety:p8-storm", goalAttackProbe "profiles-inference-qwen-moe-schedule-safety:goal:qwen4-40l-qsa-ple-corner", goalAttackProbe "profiles-inference-qwen-moe-schedule-safety:goal:zero-bad-sched-or-gen", backwardRefuteProbe "profiles-inference-qwen-moe-schedule-safety:attack:bad-sched-or-gen"]
  bind: stdTypesDtypeRegistryCoherenceSafetyProtocol entry: stdTypesDtypeRegistryCoherenceSafetyEntry
    require_probes: [boundaryKillProbe "std-types-dtype-registry-coherence-safety:bounds", concurrencyKillProbe "std-types-dtype-registry-coherence-safety:p8-storm", goalAttackProbe "std-types-dtype-registry-coherence-safety:goal:ptq1-wire-bijection-corner", goalAttackProbe "std-types-dtype-registry-coherence-safety:goal:zero-wire-clash-or-zero-be", backwardRefuteProbe "std-types-dtype-registry-coherence-safety:attack:wire-clash-or-zero-be"]
  bind: compilerGraphIrTypesAndIndexSafetyProtocol entry: compilerGraphIrTypesAndIndexSafetyEntry
    require_probes: [boundaryKillProbe "compiler-graph-ir-types-and-index-safety:bounds", concurrencyKillProbe "compiler-graph-ir-types-and-index-safety:p8-storm", goalAttackProbe "compiler-graph-ir-types-and-index-safety:goal:fused-ir-and-index-corner", goalAttackProbe "compiler-graph-ir-types-and-index-safety:goal:zero-dup-id-or-bad-adm", backwardRefuteProbe "compiler-graph-ir-types-and-index-safety:attack:dup-id-or-bad-adm"]
  bind: kernelCpsEgraphCrucibleSafetyProtocol entry: kernelCpsEgraphCrucibleSafetyEntry
    require_probes: [boundaryKillProbe "kernel-cps-egraph-crucible-safety:bounds", concurrencyKillProbe "kernel-cps-egraph-crucible-safety:p8-storm", goalAttackProbe "kernel-cps-egraph-crucible-safety:goal:fused-egraph-pareto-corner", goalAttackProbe "kernel-cps-egraph-crucible-safety:goal:zero-bad-q4-or-sram-ovr", backwardRefuteProbe "kernel-cps-egraph-crucible-safety:attack:bad-q4-or-sram-ovr"]
  bind: modelsQwenTypesAndGqaSafetyProtocol entry: modelsQwenTypesAndGqaSafetyEntry
    require_probes: [boundaryKillProbe "models-qwen-types-and-gqa-safety:bounds", concurrencyKillProbe "models-qwen-types-and-gqa-safety:p8-storm", goalAttackProbe "models-qwen-types-and-gqa-safety:goal:qwen3-variant-kv-corner", goalAttackProbe "models-qwen-types-and-gqa-safety:goal:zero-norm-or-gqa-drift", backwardRefuteProbe "models-qwen-types-and-gqa-safety:attack:norm-or-gqa-drift"]
  bind: profilesInferenceGemmaFamilySafetyProtocol entry: profilesInferenceGemmaFamilySafetyEntry
    require_probes: [boundaryKillProbe "profiles-inference-gemma-family-safety:bounds", concurrencyKillProbe "profiles-inference-gemma-family-safety:p8-storm", goalAttackProbe "profiles-inference-gemma-family-safety:goal:gemma4-moe-dense-cache-corner", goalAttackProbe "profiles-inference-gemma-family-safety:goal:zero-bad-nl-or-gen", backwardRefuteProbe "profiles-inference-gemma-family-safety:attack:bad-nl-or-gen"]
  bind: stdProtocolsTypesAndEpochSafetyProtocol entry: stdProtocolsTypesAndEpochSafetyEntry
    require_probes: [boundaryKillProbe "std-protocols-types-and-epoch-safety:bounds", concurrencyKillProbe "std-protocols-types-and-epoch-safety:p8-storm", goalAttackProbe "std-protocols-types-and-epoch-safety:goal:zero-alloc-epoch-stage-corner", goalAttackProbe "std-protocols-types-and-epoch-safety:goal:zero-struct-bypass-or-leak", backwardRefuteProbe "std-protocols-types-and-epoch-safety:attack:struct-bypass-or-leak"]
  bind: compilerExtensionRegistryTypesSafetyProtocol entry: compilerExtensionRegistryTypesSafetyEntry
    require_probes: [boundaryKillProbe "compiler-extension-registry-types-safety:bounds", concurrencyKillProbe "compiler-extension-registry-types-safety:p8-storm", goalAttackProbe "compiler-extension-registry-types-safety:goal:det-regime-index-corner", goalAttackProbe "compiler-extension-registry-types-safety:goal:zero-bad-dev-or-dup-ext", backwardRefuteProbe "compiler-extension-registry-types-safety:attack:bad-dev-or-dup-ext"]
  bind: kernelTileScheduleTypesSafetyProtocol entry: kernelTileScheduleTypesSafetyEntry
    require_probes: [boundaryKillProbe "kernel-tile-schedule-types-safety:bounds", concurrencyKillProbe "kernel-tile-schedule-types-safety:p8-storm", goalAttackProbe "kernel-tile-schedule-types-safety:goal:acyclic-wave-index-corner", goalAttackProbe "kernel-tile-schedule-types-safety:goal:zero-cycle-or-bad-legal", backwardRefuteProbe "kernel-tile-schedule-types-safety:attack:cycle-or-bad-legal"]
  bind: modelsLlamaTypesAndGqaSafetyProtocol entry: modelsLlamaTypesAndGqaSafetyEntry
    require_probes: [boundaryKillProbe "models-llama-types-and-gqa-safety:bounds", concurrencyKillProbe "models-llama-types-and-gqa-safety:p8-storm", goalAttackProbe "models-llama-types-and-gqa-safety:goal:llama31-70b-fp8-kv-corner", goalAttackProbe "models-llama-types-and-gqa-safety:goal:zero-bad-gqa-or-bias", backwardRefuteProbe "models-llama-types-and-gqa-safety:attack:bad-gqa-or-bias"]
  bind: profilesInferenceOpenjevCompactSafetyProtocol entry: profilesInferenceOpenjevCompactSafetyEntry
    require_probes: [boundaryKillProbe "profiles-inference-openjev-compact-safety:bounds", concurrencyKillProbe "profiles-inference-openjev-compact-safety:p8-storm", goalAttackProbe "profiles-inference-openjev-compact-safety:goal:q2t-brier-and-cache-corner", goalAttackProbe "profiles-inference-openjev-compact-safety:goal:zero-bad-brier-or-dim", backwardRefuteProbe "profiles-inference-openjev-compact-safety:attack:bad-brier-or-dim"]
  bind: stdLeaseBeladyMoeEnvelopeSafetyProtocol entry: stdLeaseBeladyMoeEnvelopeSafetyEntry
    require_probes: [boundaryKillProbe "std-lease-belady-moe-envelope-safety:bounds", concurrencyKillProbe "std-lease-belady-moe-envelope-safety:p8-storm", goalAttackProbe "std-lease-belady-moe-envelope-safety:goal:warm-prefill-top1-corner", goalAttackProbe "std-lease-belady-moe-envelope-safety:goal:zero-swap-or-top1-drop", backwardRefuteProbe "std-lease-belady-moe-envelope-safety:attack:swap-or-top1-drop"]
  bind: compilerContractDecoderTypesSafetyProtocol entry: compilerContractDecoderTypesSafetyEntry
    require_probes: [boundaryKillProbe "compiler-contract-decoder-types-safety:bounds", concurrencyKillProbe "compiler-contract-decoder-types-safety:p8-storm", goalAttackProbe "compiler-contract-decoder-types-safety:goal:contract-decoder-rollback-corner", goalAttackProbe "compiler-contract-decoder-types-safety:goal:zero-waste-overflow-or-bad-mode", backwardRefuteProbe "compiler-contract-decoder-types-safety:attack:waste-overflow-or-bad-mode"]
  bind: kernelTileLangTypesSafetyProtocol entry: kernelTileLangTypesSafetyEntry
    require_probes: [boundaryKillProbe "kernel-tile-lang-types-safety:bounds", concurrencyKillProbe "kernel-tile-lang-types-safety:p8-storm", goalAttackProbe "kernel-tile-lang-types-safety:goal:metal-flash-tile-regcap-corner", goalAttackProbe "kernel-tile-lang-types-safety:goal:zero-stride-drift-or-reg-spill", backwardRefuteProbe "kernel-tile-lang-types-safety:attack:stride-drift-or-reg-spill"]
  bind: modelsGemmaTypesAndProfileSafetyProtocol entry: modelsGemmaTypesAndProfileSafetyEntry
    require_probes: [boundaryKillProbe "models-gemma-types-and-profile-safety:bounds", concurrencyKillProbe "models-gemma-types-and-profile-safety:p8-storm", goalAttackProbe "models-gemma-types-and-profile-safety:goal:gemma4-31b-swa-global-corner", goalAttackProbe "models-gemma-types-and-profile-safety:goal:zero-bad-gemma-arch-or-sched", backwardRefuteProbe "models-gemma-types-and-profile-safety:attack:bad-gemma-arch-or-sched"]
  bind: profilesInferenceModelSpecContractsSafetyProtocol entry: profilesInferenceModelSpecContractsSafetyEntry
    require_probes: [boundaryKillProbe "profiles-inference-model-spec-contracts-safety:bounds", concurrencyKillProbe "profiles-inference-model-spec-contracts-safety:p8-storm", goalAttackProbe "profiles-inference-model-spec-contracts-safety:goal:gemma4-moe-spec-and-idx-corner", goalAttackProbe "profiles-inference-model-spec-contracts-safety:goal:zero-bad-gqa-moe-or-dup-bind", backwardRefuteProbe "profiles-inference-model-spec-contracts-safety:attack:bad-gqa-moe-or-dup-bind"]
  bind: stdContractsEpistemicSedimentPortSafetyProtocol entry: stdContractsEpistemicSedimentPortSafetyEntry
    require_probes: [boundaryKillProbe "std-contracts-epistemic-sediment-port-safety:bounds", concurrencyKillProbe "std-contracts-epistemic-sediment-port-safety:p8-storm", goalAttackProbe "std-contracts-epistemic-sediment-port-safety:goal:scoped-disable-and-cas-corner", goalAttackProbe "std-contracts-epistemic-sediment-port-safety:goal:zero-scope-leak-or-bad-id", backwardRefuteProbe "std-contracts-epistemic-sediment-port-safety:attack:scope-leak-or-bad-id"]
  bind: compilerAscentSchedulerTypesSafetyProtocol entry: compilerAscentSchedulerTypesSafetyEntry
    require_probes: [boundaryKillProbe "compiler-ascent-scheduler-types-safety:bounds", concurrencyKillProbe "compiler-ascent-scheduler-types-safety:p8-storm", goalAttackProbe "compiler-ascent-scheduler-types-safety:goal:edb-lut-and-bitmask-corner", goalAttackProbe "compiler-ascent-scheduler-types-safety:goal:zero-arity-or-tick-drift", backwardRefuteProbe "compiler-ascent-scheduler-types-safety:attack:arity-or-tick-drift"]
  bind: profilesConfigTypesAndDomainSafetyProtocol entry: profilesConfigTypesAndDomainSafetyEntry
    require_probes: [boundaryKillProbe "profiles-config-types-and-domain-safety:bounds", concurrencyKillProbe "profiles-config-types-and-domain-safety:p8-storm", goalAttackProbe "profiles-config-types-and-domain-safety:goal:domain-kind-and-alias-corner", goalAttackProbe "profiles-config-types-and-domain-safety:goal:zero-self-alias-or-retired-hit", backwardRefuteProbe "profiles-config-types-and-domain-safety:attack:self-alias-or-retired-hit"]
  bind: reasoningEvolutionTransportInterfaceSafetyProtocol entry: reasoningEvolutionTransportInterfaceSafetyEntry
    require_probes: [boundaryKillProbe "reasoning-evolution-transport-interface-safety:bounds", concurrencyKillProbe "reasoning-evolution-transport-interface-safety:p8-storm", goalAttackProbe "reasoning-evolution-transport-interface-safety:goal:raw-slab-and-span-corner", goalAttackProbe "reasoning-evolution-transport-interface-safety:goal:zero-bad-slab-or-span-oob", backwardRefuteProbe "reasoning-evolution-transport-interface-safety:attack:bad-slab-or-span-oob"]
  bind: serverIdwrMeshClusterRouterPolicySafetyProtocol entry: serverIdwrMeshClusterRouterPolicySafetyEntry
    require_probes: [boundaryKillProbe "server-idwr-mesh-cluster-router-policy-safety:bounds", concurrencyKillProbe "server-idwr-mesh-cluster-router-policy-safety:p8-storm", goalAttackProbe "server-idwr-mesh-cluster-router-policy-safety:goal:http-status-and-filter-corner", goalAttackProbe "server-idwr-mesh-cluster-router-policy-safety:goal:zero-bad-port-or-status-oob", backwardRefuteProbe "server-idwr-mesh-cluster-router-policy-safety:attack:bad-port-or-status-oob"]
  bind: stdTelemetryTypesAndMetricEntrySafetyProtocol entry: stdTelemetryTypesAndMetricEntrySafetyEntry
    require_probes: [boundaryKillProbe "std-telemetry-types-and-metric-entry-safety:bounds", concurrencyKillProbe "std-telemetry-types-and-metric-entry-safety:p8-storm", goalAttackProbe "std-telemetry-types-and-metric-entry-safety:goal:metric-bitmask-mean-corner", goalAttackProbe "std-telemetry-types-and-metric-entry-safety:goal:zero-phantom-or-max-drift", backwardRefuteProbe "std-telemetry-types-and-metric-entry-safety:attack:phantom-or-max-drift"]
  bind: runtimeEmmuKvScopeIsolationSafetyProtocol entry: runtimeEmmuKvScopeIsolationSafetyEntry
    require_probes: [boundaryKillProbe "runtime-emmu-kv-scope-isolation-safety:bounds", concurrencyKillProbe "runtime-emmu-kv-scope-isolation-safety:p8-storm", goalAttackProbe "runtime-emmu-kv-scope-isolation-safety:goal:four-tuple-delim-and-hit-corner", goalAttackProbe "runtime-emmu-kv-scope-isolation-safety:goal:zero-delim-or-cross-tenant", backwardRefuteProbe "runtime-emmu-kv-scope-isolation-safety:attack:delim-or-cross-tenant"]
  bind: serverIdwrMeshHttpRouterSafetyProtocol entry: serverIdwrMeshHttpRouterSafetyEntry
    require_probes: [boundaryKillProbe "server-idwr-mesh-http-router-safety:bounds", concurrencyKillProbe "server-idwr-mesh-http-router-safety:p8-storm", goalAttackProbe "server-idwr-mesh-http-router-safety:goal:cl-parse-and-utf8-len-corner", goalAttackProbe "server-idwr-mesh-http-router-safety:goal:zero-cl-smuggle-or-crlf", backwardRefuteProbe "server-idwr-mesh-http-router-safety:attack:cl-smuggle-or-crlf"]
  bind: profilesPlatformsUniversalMachineSafetyProtocol entry: profilesPlatformsUniversalMachineSafetyEntry
    require_probes: [boundaryKillProbe "profiles-platforms-universal-machine-safety:bounds", concurrencyKillProbe "profiles-platforms-universal-machine-safety:p8-storm", goalAttackProbe "profiles-platforms-universal-machine-safety:goal:five-arch-index-and-sram-corner", goalAttackProbe "profiles-platforms-universal-machine-safety:goal:zero-missing-arch-or-unforced", backwardRefuteProbe "profiles-platforms-universal-machine-safety:attack:missing-arch-or-unforced"]
  bind: reasoningDeclarativeOperatorTypesSafetyProtocol entry: reasoningDeclarativeOperatorTypesSafetyEntry
    require_probes: [boundaryKillProbe "reasoning-declarative-operator-types-safety:bounds", concurrencyKillProbe "reasoning-declarative-operator-types-safety:p8-storm", goalAttackProbe "reasoning-declarative-operator-types-safety:goal:slot-envelope-verdict-corner", goalAttackProbe "reasoning-declarative-operator-types-safety:goal:zero-inverted-delta-or-verdict", backwardRefuteProbe "reasoning-declarative-operator-types-safety:attack:inverted-delta-or-verdict"]
  bind: kernelTileLangContractAlgebraSafetyProtocol entry: kernelTileLangContractAlgebraSafetyEntry
    require_probes: [boundaryKillProbe "kernel-tile-lang-contract-algebra-safety:bounds", concurrencyKillProbe "kernel-tile-lang-contract-algebra-safety:p8-storm", goalAttackProbe "kernel-tile-lang-contract-algebra-safety:goal:sram-mma-eqset-algebra-corner", goalAttackProbe "kernel-tile-lang-contract-algebra-safety:goal:zero-divzero-or-neg-sram", backwardRefuteProbe "kernel-tile-lang-contract-algebra-safety:attack:divzero-or-neg-sram"]
  bind: runtimeEmmuKvLogitsSamplerSafetyProtocol entry: runtimeEmmuKvLogitsSamplerSafetyEntry
    require_probes: [boundaryKillProbe "runtime-emmu-kv-logits-sampler-safety:bounds", concurrencyKillProbe "runtime-emmu-kv-logits-sampler-safety:p8-storm", goalAttackProbe "runtime-emmu-kv-logits-sampler-safety:goal:bias-clamp-and-topk-corner", goalAttackProbe "runtime-emmu-kv-logits-sampler-safety:goal:zero-nan-bias-or-bad-fp", backwardRefuteProbe "runtime-emmu-kv-logits-sampler-safety:attack:nan-bias-or-bad-fp"]
  bind: serverHttpPlaneAuditPolicyServingSafetyProtocol entry: serverHttpPlaneAuditPolicyServingSafetyEntry
    require_probes: [boundaryKillProbe "server-http-plane-audit-policy-serving-safety:bounds", concurrencyKillProbe "server-http-plane-audit-policy-serving-safety:p8-storm", goalAttackProbe "server-http-plane-audit-policy-serving-safety:goal:route-lut-and-detail-corner", goalAttackProbe "server-http-plane-audit-policy-serving-safety:goal:zero-crlf-or-bad-kind", backwardRefuteProbe "server-http-plane-audit-policy-serving-safety:attack:crlf-or-bad-kind"]
  bind: profilesInferenceTypesContractSafetyProtocol entry: profilesInferenceTypesContractSafetyEntry
    require_probes: [boundaryKillProbe "profiles-inference-types-contract-safety:bounds", concurrencyKillProbe "profiles-inference-types-contract-safety:p8-storm", goalAttackProbe "profiles-inference-types-contract-safety:goal:matrix-bijection-and-enum-corner", goalAttackProbe "profiles-inference-types-contract-safety:goal:zero-dup-dtype-or-watermark", backwardRefuteProbe "profiles-inference-types-contract-safety:attack:dup-dtype-or-watermark"]
  bind: reasoningDecisionHeadProfilesSafetyProtocol entry: reasoningDecisionHeadProfilesSafetyEntry
    require_probes: [boundaryKillProbe "reasoning-decision-head-profiles-safety:bounds", concurrencyKillProbe "reasoning-decision-head-profiles-safety:p8-storm", goalAttackProbe "reasoning-decision-head-profiles-safety:goal:align-pow2-and-kernel-corner", goalAttackProbe "reasoning-decision-head-profiles-safety:goal:zero-bad-align-or-typo", backwardRefuteProbe "reasoning-decision-head-profiles-safety:attack:bad-align-or-typo"]
  bind: stdTestingTypesContractSafetyProtocol entry: stdTestingTypesContractSafetyEntry
    require_probes: [boundaryKillProbe "std-testing-types-contract-safety:bounds", concurrencyKillProbe "std-testing-types-contract-safety:p8-storm", goalAttackProbe "std-testing-types-contract-safety:goal:alias-lut-and-order-corner", goalAttackProbe "std-testing-types-contract-safety:goal:zero-bad-class-or-vacuous", backwardRefuteProbe "std-testing-types-contract-safety:attack:bad-class-or-vacuous"]
  bind: runtimeEmmuKvWaveRuntimeSafetyProtocol entry: runtimeEmmuKvWaveRuntimeSafetyEntry
    require_probes: [boundaryKillProbe "runtime-emmu-kv-wave-runtime-safety:bounds", concurrencyKillProbe "runtime-emmu-kv-wave-runtime-safety:p8-storm", goalAttackProbe "runtime-emmu-kv-wave-runtime-safety:goal:seed-clamp-and-mtp-corner", goalAttackProbe "runtime-emmu-kv-wave-runtime-safety:goal:zero-nan-seed-or-oob-tok", backwardRefuteProbe "runtime-emmu-kv-wave-runtime-safety:attack:nan-seed-or-oob-tok"]
  bind: serverIdwrMeshZerocopyHeadSafetyProtocol entry: serverIdwrMeshZerocopyHeadSafetyEntry
    require_probes: [boundaryKillProbe "server-idwr-mesh-zerocopy-head-safety:bounds", concurrencyKillProbe "server-idwr-mesh-zerocopy-head-safety:p8-storm", goalAttackProbe "server-idwr-mesh-zerocopy-head-safety:goal:wave-tile-and-breathe-corner", goalAttackProbe "server-idwr-mesh-zerocopy-head-safety:goal:zero-oob-stride-or-closed-head", backwardRefuteProbe "server-idwr-mesh-zerocopy-head-safety:attack:oob-stride-or-closed-head"]
  bind: profilesInferenceDeepseekMlaSafetyProtocol entry: profilesInferenceDeepseekMlaSafetyEntry
    require_probes: [boundaryKillProbe "profiles-inference-deepseek-mla-safety:bounds", concurrencyKillProbe "profiles-inference-deepseek-mla-safety:p8-storm", goalAttackProbe "profiles-inference-deepseek-mla-safety:goal:mla-moe-and-plan-lut-corner", goalAttackProbe "profiles-inference-deepseek-mla-safety:goal:zero-bad-backend-or-gen", backwardRefuteProbe "profiles-inference-deepseek-mla-safety:attack:bad-backend-or-gen"]
  bind: reasoningAscentFederationOracleSafetyProtocol entry: reasoningAscentFederationOracleSafetyEntry
    require_probes: [boundaryKillProbe "reasoning-ascent-federation-oracle-safety:bounds", concurrencyKillProbe "reasoning-ascent-federation-oracle-safety:p8-storm", goalAttackProbe "reasoning-ascent-federation-oracle-safety:goal:quota-lut-and-mask-corner", goalAttackProbe "reasoning-ascent-federation-oracle-safety:goal:zero-malformed-or-revoked", backwardRefuteProbe "reasoning-ascent-federation-oracle-safety:attack:malformed-or-revoked"]
  bind: stdCacheTypesContractSafetyProtocol entry: stdCacheTypesContractSafetyEntry
    require_probes: [boundaryKillProbe "std-cache-types-contract-safety:bounds", concurrencyKillProbe "std-cache-types-contract-safety:p8-storm", goalAttackProbe "std-cache-types-contract-safety:goal:pin-guard-and-ttl-corner", goalAttackProbe "std-cache-types-contract-safety:goal:zero-pinned-evict-or-bad-stat", backwardRefuteProbe "std-cache-types-contract-safety:attack:pinned-evict-or-bad-stat"]
  bind: runtimeEmmuKvBlueprintAdmissionSafetyProtocol entry: runtimeEmmuKvBlueprintAdmissionSafetyEntry
    require_probes: [boundaryKillProbe "runtime-emmu-kv-blueprint-admission-safety:bounds", concurrencyKillProbe "runtime-emmu-kv-blueprint-admission-safety:p8-storm", goalAttackProbe "runtime-emmu-kv-blueprint-admission-safety:goal:tier-partition-and-lut-corner", goalAttackProbe "runtime-emmu-kv-blueprint-admission-safety:goal:zero-malformed-or-over-budget", backwardRefuteProbe "runtime-emmu-kv-blueprint-admission-safety:attack:malformed-or-over-budget"]
  bind: serverIdwrMeshDepthWidthSafetyProtocol entry: serverIdwrMeshDepthWidthSafetyEntry
    require_probes: [boundaryKillProbe "server-idwr-mesh-depth-width-safety:bounds", concurrencyKillProbe "server-idwr-mesh-depth-width-safety:p8-storm", goalAttackProbe "server-idwr-mesh-depth-width-safety:goal:exit-gate-and-tail-resume-corner", goalAttackProbe "server-idwr-mesh-depth-width-safety:goal:zero-nan-ppm-or-bad-resume", backwardRefuteProbe "server-idwr-mesh-depth-width-safety:attack:nan-ppm-or-bad-resume"]
  bind: profilesPlatformsTilePrototypesSafetyProtocol entry: profilesPlatformsTilePrototypesSafetyEntry
    require_probes: [boundaryKillProbe "profiles-platforms-tile-prototypes-safety:bounds", concurrencyKillProbe "profiles-platforms-tile-prototypes-safety:p8-storm", goalAttackProbe "profiles-platforms-tile-prototypes-safety:goal:sram-contract-and-stage-corner", goalAttackProbe "profiles-platforms-tile-prototypes-safety:goal:zero-bad-sram-or-dim", backwardRefuteProbe "profiles-platforms-tile-prototypes-safety:attack:bad-sram-or-dim"]
  bind: reasoningEvolutionEngineSafetyProtocol entry: reasoningEvolutionEngineSafetyEntry
    require_probes: [boundaryKillProbe "reasoning-evolution-engine-safety:bounds", concurrencyKillProbe "reasoning-evolution-engine-safety:p8-storm", goalAttackProbe "reasoning-evolution-engine-safety:goal:route-lut-and-reserve-corner", goalAttackProbe "reasoning-evolution-engine-safety:goal:zero-uncert-prod-or-bad-cfg", backwardRefuteProbe "reasoning-evolution-engine-safety:attack:uncert-prod-or-bad-cfg"]
  bind: stdTelemetryCollectorSafetyProtocol entry: stdTelemetryCollectorSafetyEntry
    require_probes: [boundaryKillProbe "std-telemetry-collector-safety:bounds", concurrencyKillProbe "std-telemetry-collector-safety:p8-storm", goalAttackProbe "std-telemetry-collector-safety:goal:u60-sat-and-prom-corner", goalAttackProbe "std-telemetry-collector-safety:goal:zero-u60-wrap-or-bad-init", backwardRefuteProbe "std-telemetry-collector-safety:attack:u60-wrap-or-bad-init"]
  bind: runtimeEmmuKvRadixPrefixSafetyProtocol entry: runtimeEmmuKvRadixPrefixSafetyEntry
    require_probes: [boundaryKillProbe "runtime-emmu-kv-radix-prefix-safety:bounds", concurrencyKillProbe "runtime-emmu-kv-radix-prefix-safety:p8-storm", goalAttackProbe "runtime-emmu-kv-radix-prefix-safety:goal:pin-ttl-and-evict-corner", goalAttackProbe "runtime-emmu-kv-radix-prefix-safety:goal:zero-closed-or-bad-u64", backwardRefuteProbe "runtime-emmu-kv-radix-prefix-safety:attack:closed-or-bad-u64"]
  bind: serverDeltaStrataTimelineSafetyProtocol entry: serverDeltaStrataTimelineSafetyEntry
    require_probes: [boundaryKillProbe "server-delta-strata-timeline-safety:bounds", concurrencyKillProbe "server-delta-strata-timeline-safety:p8-storm", goalAttackProbe "server-delta-strata-timeline-safety:goal:post-lut-and-path-corner", goalAttackProbe "server-delta-strata-timeline-safety:goal:zero-dotdot-or-no-tl", backwardRefuteProbe "server-delta-strata-timeline-safety:attack:dotdot-or-no-tl"]
  bind: profilesInferenceLlamaMoeSafetyProtocol entry: profilesInferenceLlamaMoeSafetyEntry
    require_probes: [boundaryKillProbe "profiles-inference-llama-moe-safety:bounds", concurrencyKillProbe "profiles-inference-llama-moe-safety:p8-storm", goalAttackProbe "profiles-inference-llama-moe-safety:goal:lower-lut-and-plan-corner", goalAttackProbe "profiles-inference-llama-moe-safety:goal:zero-bad-backend-or-nl", backwardRefuteProbe "profiles-inference-llama-moe-safety:attack:bad-backend-or-nl"]
  bind: reasoningEvidenceTypesSafetyProtocol entry: reasoningEvidenceTypesSafetyEntry
    require_probes: [boundaryKillProbe "reasoning-evidence-types-safety:bounds", concurrencyKillProbe "reasoning-evidence-types-safety:p8-storm", goalAttackProbe "reasoning-evidence-types-safety:goal:slot-lut-and-sealed-corner", goalAttackProbe "reasoning-evidence-types-safety:goal:zero-empty-dep-or-unsealed", backwardRefuteProbe "reasoning-evidence-types-safety:attack:empty-dep-or-unsealed"]
  bind: stdOpsNoncryptoHashSafetyProtocol entry: stdOpsNoncryptoHashSafetyEntry
    require_probes: [boundaryKillProbe "std-ops-noncrypto-hash-safety:bounds", concurrencyKillProbe "std-ops-noncrypto-hash-safety:p8-storm", goalAttackProbe "std-ops-noncrypto-hash-safety:goal:split-limb-and-crc32c-corner", goalAttackProbe "std-ops-noncrypto-hash-safety:goal:zero-inverted-slice-or-nbytes", backwardRefuteProbe "std-ops-noncrypto-hash-safety:attack:inverted-slice-or-nbytes"]
  bind: runtimeEmmuKvArenaRuntimeSafetyProtocol entry: runtimeEmmuKvArenaRuntimeSafetyEntry
    require_probes: [boundaryKillProbe "runtime-emmu-kv-arena-runtime-safety:bounds", concurrencyKillProbe "runtime-emmu-kv-arena-runtime-safety:p8-storm", goalAttackProbe "runtime-emmu-kv-arena-runtime-safety:goal:arena-dfa-and-bitset-corner", goalAttackProbe "runtime-emmu-kv-arena-runtime-safety:goal:zero-bad-dim-or-neg-state", backwardRefuteProbe "runtime-emmu-kv-arena-runtime-safety:attack:bad-dim-or-neg-state"]
  bind: serverIdwrMeshControlplaneBaseSafetyProtocol entry: serverIdwrMeshControlplaneBaseSafetyEntry
    require_probes: [boundaryKillProbe "server-idwr-mesh-controlplane-base-safety:bounds", concurrencyKillProbe "server-idwr-mesh-controlplane-base-safety:p8-storm", goalAttackProbe "server-idwr-mesh-controlplane-base-safety:goal:status-lut-and-prom-corner", goalAttackProbe "server-idwr-mesh-controlplane-base-safety:goal:zero-dotdot-or-bad-metric", backwardRefuteProbe "server-idwr-mesh-controlplane-base-safety:attack:dotdot-or-bad-metric"]
  bind: profilesInferenceInterfaceSafetyProtocol entry: profilesInferenceInterfaceSafetyEntry
    require_probes: [boundaryKillProbe "profiles-inference-interface-safety:bounds", concurrencyKillProbe "profiles-inference-interface-safety:p8-storm", goalAttackProbe "profiles-inference-interface-safety:goal:export-lut-and-seal-corner", goalAttackProbe "profiles-inference-interface-safety:goal:zero-unknown-slot-or-unsealed", backwardRefuteProbe "profiles-inference-interface-safety:attack:unknown-slot-or-unsealed"]
  bind: reasoningDecisionHeadCoreSafetyProtocol entry: reasoningDecisionHeadCoreSafetyEntry
    require_probes: [boundaryKillProbe "reasoning-decision-head-core-safety:bounds", concurrencyKillProbe "reasoning-decision-head-core-safety:p8-storm", goalAttackProbe "reasoning-decision-head-core-safety:goal:unroll4-and-softmax-corner", goalAttackProbe "reasoning-decision-head-core-safety:goal:zero-nan-temp-or-bad-geom", backwardRefuteProbe "reasoning-decision-head-core-safety:attack:nan-temp-or-bad-geom"]
  bind: stdContractsExecPlatformPortSafetyProtocol entry: stdContractsExecPlatformPortSafetyEntry
    require_probes: [boundaryKillProbe "std-contracts-exec-platform-port-safety:bounds", concurrencyKillProbe "std-contracts-exec-platform-port-safety:p8-storm", goalAttackProbe "std-contracts-exec-platform-port-safety:goal:builtin-lut-and-cow-corner", goalAttackProbe "std-contracts-exec-platform-port-safety:goal:zero-bad-proto-or-waterline", backwardRefuteProbe "std-contracts-exec-platform-port-safety:attack:bad-proto-or-waterline"]
  bind: runtimeEmmuKvSuperwavePureOpsSafetyProtocol entry: runtimeEmmuKvSuperwavePureOpsSafetyEntry
    require_probes: [boundaryKillProbe "runtime-emmu-kv-superwave-pure-ops-safety:bounds", concurrencyKillProbe "runtime-emmu-kv-superwave-pure-ops-safety:p8-storm", goalAttackProbe "runtime-emmu-kv-superwave-pure-ops-safety:goal:merkle-tree-and-tier-lut-corner", goalAttackProbe "runtime-emmu-kv-superwave-pure-ops-safety:goal:zero-bad-plan-or-zero-dom", backwardRefuteProbe "runtime-emmu-kv-superwave-pure-ops-safety:attack:bad-plan-or-zero-dom"]
  bind: serverHttpDecisionStreamTypesSafetyProtocol entry: serverHttpDecisionStreamTypesSafetyEntry
    require_probes: [boundaryKillProbe "server-http-decision-stream-types-safety:bounds", concurrencyKillProbe "server-http-decision-stream-types-safety:p8-storm", goalAttackProbe "server-http-decision-stream-types-safety:goal:profile-lut-and-chunk-corner", goalAttackProbe "server-http-decision-stream-types-safety:goal:zero-lock-io-or-bad-chunk", backwardRefuteProbe "server-http-decision-stream-types-safety:attack:lock-io-or-bad-chunk"]
  bind: profilesPlatformsAppleSiliconProSafetyProtocol entry: profilesPlatformsAppleSiliconProSafetyEntry
    require_probes: [boundaryKillProbe "profiles-platforms-apple-silicon-pro-safety:bounds", concurrencyKillProbe "profiles-platforms-apple-silicon-pro-safety:p8-storm", goalAttackProbe "profiles-platforms-apple-silicon-pro-safety:goal:factor-lut-and-seal-corner", goalAttackProbe "profiles-platforms-apple-silicon-pro-safety:goal:zero-bad-factor-or-tier", backwardRefuteProbe "profiles-platforms-apple-silicon-pro-safety:attack:bad-factor-or-tier"]
  bind: reasoningEvolutionRegimeMarkovSafetyProtocol entry: reasoningEvolutionRegimeMarkovSafetyEntry
    require_probes: [boundaryKillProbe "reasoning-evolution-regime-markov-safety:bounds", concurrencyKillProbe "reasoning-evolution-regime-markov-safety:p8-storm", goalAttackProbe "reasoning-evolution-regime-markov-safety:goal:backoff-sybil-and-convex-corner", goalAttackProbe "reasoning-evolution-regime-markov-safety:goal:zero-bad-id-or-sybil-breach", backwardRefuteProbe "reasoning-evolution-regime-markov-safety:attack:bad-id-or-sybil-breach"]
  bind: stdContractsBlindGpuDeviceCapSafetyProtocol entry: stdContractsBlindGpuDeviceCapSafetyEntry
    require_probes: [boundaryKillProbe "std-contracts-blind-gpu-device-cap-safety:bounds", concurrencyKillProbe "std-contracts-blind-gpu-device-cap-safety:p8-storm", goalAttackProbe "std-contracts-blind-gpu-device-cap-safety:goal:op-lut-and-hermetic-corner", goalAttackProbe "std-contracts-blind-gpu-device-cap-safety:goal:zero-oob-buf-or-bad-tkt", backwardRefuteProbe "std-contracts-blind-gpu-device-cap-safety:attack:oob-buf-or-bad-tkt"]
  bind: runtimeEmmuKvDelcRightAffineSafetyProtocol entry: runtimeEmmuKvDelcRightAffineSafetyEntry
    require_probes: [boundaryKillProbe "runtime-emmu-kv-delc-right-affine-safety:bounds", concurrencyKillProbe "runtime-emmu-kv-delc-right-affine-safety:p8-storm", goalAttackProbe "runtime-emmu-kv-delc-right-affine-safety:goal:semigroup-bridge-and-rope-corner", goalAttackProbe "runtime-emmu-kv-delc-right-affine-safety:goal:zero-unstable-or-over-budget", backwardRefuteProbe "runtime-emmu-kv-delc-right-affine-safety:attack:unstable-or-over-budget"]
  bind: serverWireMetricsHooksSafetyProtocol entry: serverWireMetricsHooksSafetyEntry
    require_probes: [boundaryKillProbe "server-wire-metrics-hooks-safety:bounds", concurrencyKillProbe "server-wire-metrics-hooks-safety:p8-storm", goalAttackProbe "server-wire-metrics-hooks-safety:goal:slot-lut-and-provider-corner", goalAttackProbe "server-wire-metrics-hooks-safety:goal:zero-neg-stat-or-bad-slot", backwardRefuteProbe "server-wire-metrics-hooks-safety:attack:neg-stat-or-bad-slot"]
  bind: profilesPlatformsCudaTensorSafetyProtocol entry: profilesPlatformsCudaTensorSafetyEntry
    require_probes: [boundaryKillProbe "profiles-platforms-cuda-tensor-safety:bounds", concurrencyKillProbe "profiles-platforms-cuda-tensor-safety:p8-storm", goalAttackProbe "profiles-platforms-cuda-tensor-safety:goal:factor-lut-and-seal-corner", goalAttackProbe "profiles-platforms-cuda-tensor-safety:goal:zero-bad-factor-or-tier", backwardRefuteProbe "profiles-platforms-cuda-tensor-safety:attack:bad-factor-or-tier"]
  bind: reasoningEvolutionEnsembleFederationSafetyProtocol entry: reasoningEvolutionEnsembleFederationSafetyEntry
    require_probes: [boundaryKillProbe "reasoning-evolution-ensemble-federation-safety:bounds", concurrencyKillProbe "reasoning-evolution-ensemble-federation-safety:p8-storm", goalAttackProbe "reasoning-evolution-ensemble-federation-safety:goal:bridge-epoch-and-defed-corner", goalAttackProbe "reasoning-evolution-ensemble-federation-safety:goal:zero-defed-leak-or-bad-id", backwardRefuteProbe "reasoning-evolution-ensemble-federation-safety:attack:defed-leak-or-bad-id"]
  bind: stdCacheDomainsSafetyProtocol entry: stdCacheDomainsSafetyEntry
    require_probes: [boundaryKillProbe "std-cache-domains-safety:bounds", concurrencyKillProbe "std-cache-domains-safety:p8-storm", goalAttackProbe "std-cache-domains-safety:goal:preintern-syms-and-domain-corner", goalAttackProbe "std-cache-domains-safety:goal:zero-bad-prefix-or-cap", backwardRefuteProbe "std-cache-domains-safety:attack:bad-prefix-or-cap"]
  bind: runtimeEmmuKvDurableCheckpointCodecSafetyProtocol entry: runtimeEmmuKvDurableCheckpointCodecSafetyEntry
    require_probes: [boundaryKillProbe "runtime-emmu-kv-durable-checkpoint-codec-safety:bounds", concurrencyKillProbe "runtime-emmu-kv-durable-checkpoint-codec-safety:p8-storm", goalAttackProbe "runtime-emmu-kv-durable-checkpoint-codec-safety:goal:seal-and-ab-arb-corner", goalAttackProbe "runtime-emmu-kv-durable-checkpoint-codec-safety:goal:zero-tamper-or-regress", backwardRefuteProbe "runtime-emmu-kv-durable-checkpoint-codec-safety:attack:tamper-or-regress"]
  bind: serverDeltaStrataIncrementalWitnessSafetyProtocol entry: serverDeltaStrataIncrementalWitnessSafetyEntry
    require_probes: [boundaryKillProbe "server-delta-strata-incremental-witness-safety:bounds", concurrencyKillProbe "server-delta-strata-incremental-witness-safety:p8-storm", goalAttackProbe "server-delta-strata-incremental-witness-safety:goal:diff-route-and-ref-corner", goalAttackProbe "server-delta-strata-incremental-witness-safety:goal:zero-dotdot-or-oversize", backwardRefuteProbe "server-delta-strata-incremental-witness-safety:attack:dotdot-or-oversize"]
  bind: stdContractsDecisionHeadDeviceCapSafetyProtocol entry: stdContractsDecisionHeadDeviceCapSafetyEntry
    require_probes: [boundaryKillProbe "std-contracts-decision-head-device-cap-safety:bounds", concurrencyKillProbe "std-contracts-decision-head-device-cap-safety:p8-storm", goalAttackProbe "std-contracts-decision-head-device-cap-safety:goal:op-lut-and-dock-corner", goalAttackProbe "std-contracts-decision-head-device-cap-safety:goal:zero-unreg-or-bad-arg", backwardRefuteProbe "std-contracts-decision-head-device-cap-safety:attack:unreg-or-bad-arg"]
  bind: kernelTileLangSyntaxSafetyProtocol entry: kernelTileLangSyntaxSafetyEntry
    require_probes: [boundaryKillProbe "kernel-tile-lang-syntax-safety:bounds", concurrencyKillProbe "kernel-tile-lang-syntax-safety:p8-storm", goalAttackProbe "kernel-tile-lang-syntax-safety:goal:op-lut-and-portable-corner", goalAttackProbe "kernel-tile-lang-syntax-safety:goal:zero-vendor-or-arity-leak", backwardRefuteProbe "kernel-tile-lang-syntax-safety:attack:vendor-or-arity-leak"]
  bind: compilerGraphIrDagFlagsSafetyProtocol entry: compilerGraphIrDagFlagsSafetyEntry
    require_probes: [boundaryKillProbe "compiler-graph-ir-dag-flags-safety:bounds", concurrencyKillProbe "compiler-graph-ir-dag-flags-safety:p8-storm", goalAttackProbe "compiler-graph-ir-dag-flags-safety:goal:disjoint-masks-and-0ulp-corner", goalAttackProbe "compiler-graph-ir-dag-flags-safety:goal:zero-0ulp-or-unknown-bit", backwardRefuteProbe "compiler-graph-ir-dag-flags-safety:attack:0ulp-or-unknown-bit"]
  bind: runtimeEpistemicInfoCertSafetyProtocol entry: runtimeEpistemicInfoCertSafetyEntry
    require_probes: [boundaryKillProbe "runtime-epistemic-info-cert-safety:bounds", concurrencyKillProbe "runtime-epistemic-info-cert-safety:p8-storm", goalAttackProbe "runtime-epistemic-info-cert-safety:goal:lattice-meet-and-lut-corner", goalAttackProbe "runtime-epistemic-info-cert-safety:goal:zero-nan-or-downgrade", backwardRefuteProbe "runtime-epistemic-info-cert-safety:attack:nan-or-downgrade"]
  bind: serverIdwrMeshServingCodecSafetyProtocol entry: serverIdwrMeshServingCodecSafetyEntry
    require_probes: [boundaryKillProbe "server-idwr-mesh-serving-codec-safety:bounds", concurrencyKillProbe "server-idwr-mesh-serving-codec-safety:p8-storm", goalAttackProbe "server-idwr-mesh-serving-codec-safety:goal:alias-lut-and-depr-corner", goalAttackProbe "server-idwr-mesh-serving-codec-safety:goal:zero-dotdot-or-bad-tok", backwardRefuteProbe "server-idwr-mesh-serving-codec-safety:attack:dotdot-or-bad-tok"]
  bind: stdContractsHermeticWorldCapSafetyProtocol entry: stdContractsHermeticWorldCapSafetyEntry
    require_probes: [boundaryKillProbe "std-contracts-hermetic-world-cap-safety:bounds", concurrencyKillProbe "std-contracts-hermetic-world-cap-safety:p8-storm", goalAttackProbe "std-contracts-hermetic-world-cap-safety:goal:slices-27-and-unwind-corner", goalAttackProbe "std-contracts-hermetic-world-cap-safety:goal:zero-bad-param-or-leak", backwardRefuteProbe "std-contracts-hermetic-world-cap-safety:attack:bad-param-or-leak"]
  bind: kernelTileCrucibleMacrosSafetyProtocol entry: kernelTileCrucibleMacrosSafetyEntry
    require_probes: [boundaryKillProbe "kernel-tile-crucible-macros-safety:bounds", concurrencyKillProbe "kernel-tile-crucible-macros-safety:p8-storm", goalAttackProbe "kernel-tile-crucible-macros-safety:goal:grammar-lut-and-slot-corner", goalAttackProbe "kernel-tile-crucible-macros-safety:goal:zero-dup-or-bad-clause", backwardRefuteProbe "kernel-tile-crucible-macros-safety:attack:dup-or-bad-clause"]
  bind: profilesConfigInterfaceSafetyProtocol entry: profilesConfigInterfaceSafetyEntry
    require_probes: [boundaryKillProbe "profiles-config-interface-safety:bounds", concurrencyKillProbe "profiles-config-interface-safety:p8-storm", goalAttackProbe "profiles-config-interface-safety:goal:exports-29-and-lut-corner", goalAttackProbe "profiles-config-interface-safety:goal:zero-unk-export-or-tag", backwardRefuteProbe "profiles-config-interface-safety:attack:unk-export-or-tag"]
  bind: runtimeThinkTrapGovernorSafetyProtocol entry: runtimeThinkTrapGovernorSafetyEntry
    require_probes: [boundaryKillProbe "runtime-think-trap-governor-safety:bounds", concurrencyKillProbe "runtime-think-trap-governor-safety:p8-storm", goalAttackProbe "runtime-think-trap-governor-safety:goal:six-guard-and-barrier-corner", goalAttackProbe "runtime-think-trap-governor-safety:goal:zero-neg-slot-or-bad-receipt", backwardRefuteProbe "runtime-think-trap-governor-safety:attack:neg-slot-or-bad-receipt"]
  bind: serverStratumGraphWireSafetyProtocol entry: serverStratumGraphWireSafetyEntry
    require_probes: [boundaryKillProbe "server-stratum-graph-wire-safety:bounds", concurrencyKillProbe "server-stratum-graph-wire-safety:p8-storm", goalAttackProbe "server-stratum-graph-wire-safety:goal:dred-cone-and-wire-corner", goalAttackProbe "server-stratum-graph-wire-safety:goal:zero-dup-id-or-bad-fmt", backwardRefuteProbe "server-stratum-graph-wire-safety:attack:dup-id-or-bad-fmt"]
  bind: stdPipelinesStagesSafetyProtocol entry: stdPipelinesStagesSafetyEntry
    require_probes: [boundaryKillProbe "std-pipelines-stages-safety:bounds", concurrencyKillProbe "std-pipelines-stages-safety:p8-storm", goalAttackProbe "std-pipelines-stages-safety:goal:escape-and-lut-corner", goalAttackProbe "std-pipelines-stages-safety:goal:zero-bad-stage-or-sink", backwardRefuteProbe "std-pipelines-stages-safety:attack:bad-stage-or-sink"]
  bind: compilerGraphIrInterfaceSafetyProtocol entry: compilerGraphIrInterfaceSafetyEntry
    require_probes: [boundaryKillProbe "compiler-graph-ir-interface-safety:bounds", concurrencyKillProbe "compiler-graph-ir-interface-safety:p8-storm", goalAttackProbe "compiler-graph-ir-interface-safety:goal:exports-33-and-lut-corner", goalAttackProbe "compiler-graph-ir-interface-safety:goal:zero-unk-export-or-tag", backwardRefuteProbe "compiler-graph-ir-interface-safety:attack:unk-export-or-tag"]
  bind: kernelSubstrateInterfaceSafetyProtocol entry: kernelSubstrateInterfaceSafetyEntry
    require_probes: [boundaryKillProbe "kernel-substrate-interface-safety:bounds", concurrencyKillProbe "kernel-substrate-interface-safety:p8-storm", goalAttackProbe "kernel-substrate-interface-safety:goal:exports-39-and-lut-corner", goalAttackProbe "kernel-substrate-interface-safety:goal:zero-unk-export-or-tag", backwardRefuteProbe "kernel-substrate-interface-safety:attack:unk-export-or-tag"]
  bind: runtimeFastRpcEncodeSafetyProtocol entry: runtimeFastRpcEncodeSafetyEntry
    require_probes: [boundaryKillProbe "runtime-fast-rpc-encode-safety:bounds", concurrencyKillProbe "runtime-fast-rpc-encode-safety:p8-storm", goalAttackProbe "runtime-fast-rpc-encode-safety:goal:opcodes-16-and-wire-corner", goalAttackProbe "runtime-fast-rpc-encode-safety:goal:zero-oob-slot-or-short-vec", backwardRefuteProbe "runtime-fast-rpc-encode-safety:attack:oob-slot-or-short-vec"]
  bind: serverCausalIrServingCodecSafetyProtocol entry: serverCausalIrServingCodecSafetyEntry
    require_probes: [boundaryKillProbe "server-causal-ir-serving-codec-safety:bounds", concurrencyKillProbe "server-causal-ir-serving-codec-safety:p8-storm", goalAttackProbe "server-causal-ir-serving-codec-safety:goal:lut-and-bitemporal-corner", goalAttackProbe "server-causal-ir-serving-codec-safety:goal:zero-inverted-or-ovf-int", backwardRefuteProbe "server-causal-ir-serving-codec-safety:attack:inverted-or-ovf-int"]
  bind: stdSemanticJudgeSafetyProtocol entry: stdSemanticJudgeSafetyEntry
    require_probes: [boundaryKillProbe "std-semantic-judge-safety:bounds", concurrencyKillProbe "std-semantic-judge-safety:p8-storm", goalAttackProbe "std-semantic-judge-safety:goal:paired-swap-and-lut-corner", goalAttackProbe "std-semantic-judge-safety:goal:zero-bias-flip-or-bad-kind", backwardRefuteProbe "std-semantic-judge-safety:attack:bias-flip-or-bad-kind"]
  bind: kernelEgraphCpsMimoCrucibleSafetyProtocol entry: kernelEgraphCpsMimoCrucibleSafetyEntry
    require_probes: [boundaryKillProbe "kernel-egraph-cps-mimo-crucible-safety:bounds", concurrencyKillProbe "kernel-egraph-cps-mimo-crucible-safety:p8-storm", goalAttackProbe "kernel-egraph-cps-mimo-crucible-safety:goal:ops-8-and-0ulp-lut-corner", goalAttackProbe "kernel-egraph-cps-mimo-crucible-safety:goal:zero-non-assoc-or-unk-op", backwardRefuteProbe "kernel-egraph-cps-mimo-crucible-safety:attack:non-assoc-or-unk-op"]
  bind: reasoningEvolutionTypesSafetyProtocol entry: reasoningEvolutionTypesSafetyEntry
    require_probes: [boundaryKillProbe "reasoning-evolution-types-safety:bounds", concurrencyKillProbe "reasoning-evolution-types-safety:p8-storm", goalAttackProbe "reasoning-evolution-types-safety:goal:slots-6-and-sealed-corner", goalAttackProbe "reasoning-evolution-types-safety:goal:zero-missing-or-extra-slot", backwardRefuteProbe "reasoning-evolution-types-safety:attack:missing-or-extra-slot"]
  bind: runtimeSiliconBankPlannerSafetyProtocol entry: runtimeSiliconBankPlannerSafetyEntry
    require_probes: [boundaryKillProbe "runtime-silicon-bank-planner-safety:bounds", concurrencyKillProbe "runtime-silicon-bank-planner-safety:p8-storm", goalAttackProbe "runtime-silicon-bank-planner-safety:goal:actions-and-cursor-corner", goalAttackProbe "runtime-silicon-bank-planner-safety:goal:zero-neg-cursor-or-overcap", backwardRefuteProbe "runtime-silicon-bank-planner-safety:attack:neg-cursor-or-overcap"]
  bind: serverDeltaStrataRestSafetyProtocol entry: serverDeltaStrataRestSafetyEntry
    require_probes: [boundaryKillProbe "server-delta-strata-rest-safety:bounds", concurrencyKillProbe "server-delta-strata-rest-safety:p8-storm", goalAttackProbe "server-delta-strata-rest-safety:goal:routes-8-and-lut-corner", goalAttackProbe "server-delta-strata-rest-safety:goal:zero-oversize-or-bad-json", backwardRefuteProbe "server-delta-strata-rest-safety:attack:oversize-or-bad-json"]
  bind: stdSubstratePlatformPortCapSafetyProtocol entry: stdSubstratePlatformPortCapSafetyEntry
    require_probes: [boundaryKillProbe "std-substrate-platform-port-cap-safety:bounds", concurrencyKillProbe "std-substrate-platform-port-cap-safety:p8-storm", goalAttackProbe "std-substrate-platform-port-cap-safety:goal:slices-8-and-cas-corner", goalAttackProbe "std-substrate-platform-port-cap-safety:goal:zero-bad-gen-or-wrong-cap", backwardRefuteProbe "std-substrate-platform-port-cap-safety:attack:bad-gen-or-wrong-cap"]
  bind: kernelMimoAnnihilationCrucibleSafetyProtocol entry: kernelMimoAnnihilationCrucibleSafetyEntry
    require_probes: [boundaryKillProbe "kernel-mimo-annihilation-crucible-safety:bounds", concurrencyKillProbe "kernel-mimo-annihilation-crucible-safety:p8-storm", goalAttackProbe "kernel-mimo-annihilation-crucible-safety:goal:kernels-12-and-msl-corner", goalAttackProbe "kernel-mimo-annihilation-crucible-safety:goal:zero-bad-shape-or-gqa-mod", backwardRefuteProbe "kernel-mimo-annihilation-crucible-safety:attack:bad-shape-or-gqa-mod"]
  bind: compilerAbiCAstSafetyProtocol entry: compilerAbiCAstSafetyEntry
    require_probes: [boundaryKillProbe "compiler-abi-c-ast-safety:bounds", concurrencyKillProbe "compiler-abi-c-ast-safety:p8-storm", goalAttackProbe "compiler-abi-c-ast-safety:goal:luts-and-flatten-corner", goalAttackProbe "compiler-abi-c-ast-safety:goal:zero-nan-neg-u-or-bad-scope", backwardRefuteProbe "compiler-abi-c-ast-safety:attack:nan-neg-u-or-bad-scope"]
  bind: runtimeIdwrRouterOpsSafetyProtocol entry: runtimeIdwrRouterOpsSafetyEntry
    require_probes: [boundaryKillProbe "runtime-idwr-router-ops-safety:bounds", concurrencyKillProbe "runtime-idwr-router-ops-safety:p8-storm", goalAttackProbe "runtime-idwr-router-ops-safety:goal:profiles-and-brier-corner", goalAttackProbe "runtime-idwr-router-ops-safety:goal:zero-oob-label-or-neg-param", backwardRefuteProbe "runtime-idwr-router-ops-safety:attack:oob-label-or-neg-param"]
  bind: stdSubstrateResidencyPortCapSafetyProtocol entry: stdSubstrateResidencyPortCapSafetyEntry
    require_probes: [boundaryKillProbe "std-substrate-residency-port-cap-safety:bounds", concurrencyKillProbe "std-substrate-residency-port-cap-safety:p8-storm", goalAttackProbe "std-substrate-residency-port-cap-safety:goal:slices-5-and-cas-corner", goalAttackProbe "std-substrate-residency-port-cap-safety:goal:zero-neg-budget-or-plvl", backwardRefuteProbe "std-substrate-residency-port-cap-safety:attack:neg-budget-or-plvl"]
  bind: serverWireRouteContractSafetyProtocol entry: serverWireRouteContractSafetyEntry
    require_probes: [boundaryKillProbe "server-wire-route-contract-safety:bounds", concurrencyKillProbe "server-wire-route-contract-safety:p8-storm", goalAttackProbe "server-wire-route-contract-safety:goal:routes-5-and-query-corner", goalAttackProbe "server-wire-route-contract-safety:goal:zero-trav-or-bad-envelope", backwardRefuteProbe "server-wire-route-contract-safety:attack:trav-or-bad-envelope"]
  bind: compilerStratumAgentShieldSafetyProtocol entry: compilerStratumAgentShieldSafetyEntry
    require_probes: [boundaryKillProbe "compiler-stratum-agent-shield-safety:bounds", concurrencyKillProbe "compiler-stratum-agent-shield-safety:p8-storm", goalAttackProbe "compiler-stratum-agent-shield-safety:goal:strata-4-and-tags-corner", goalAttackProbe "compiler-stratum-agent-shield-safety:goal:zero-oob-or-nonmono-off", backwardRefuteProbe "compiler-stratum-agent-shield-safety:attack:oob-or-nonmono-off"]
  bind: kernelTileCrucibleHwTimingSafetyProtocol entry: kernelTileCrucibleHwTimingSafetyEntry
    require_probes: [boundaryKillProbe "kernel-tile-crucible-hw-timing-safety:bounds", concurrencyKillProbe "kernel-tile-crucible-hw-timing-safety:p8-storm", goalAttackProbe "kernel-tile-crucible-hw-timing-safety:goal:seeder-and-tape-corner", goalAttackProbe "kernel-tile-crucible-hw-timing-safety:goal:zero-nan-amp-or-bad-tape", backwardRefuteProbe "kernel-tile-crucible-hw-timing-safety:attack:nan-amp-or-bad-tape"]
  bind: runtimeEmmuAuditChainPolicySafetyProtocol entry: runtimeEmmuAuditChainPolicySafetyEntry
    require_probes: [boundaryKillProbe "runtime-emmu-audit-chain-policy-safety:bounds", concurrencyKillProbe "runtime-emmu-audit-chain-policy-safety:p8-storm", goalAttackProbe "runtime-emmu-audit-chain-policy-safety:goal:events-6-and-chain-corner", goalAttackProbe "runtime-emmu-audit-chain-policy-safety:goal:zero-tamper-or-stale-epoch", backwardRefuteProbe "runtime-emmu-audit-chain-policy-safety:attack:tamper-or-stale-epoch"]
  bind: stdHostDevicePortCapSafetyProtocol entry: stdHostDevicePortCapSafetyEntry
    require_probes: [boundaryKillProbe "std-host-device-port-cap-safety:bounds", concurrencyKillProbe "std-host-device-port-cap-safety:p8-storm", goalAttackProbe "std-host-device-port-cap-safety:goal:slices-2-and-cow-corner", goalAttackProbe "std-host-device-port-cap-safety:goal:zero-oob-slice-or-bad-mode", backwardRefuteProbe "std-host-device-port-cap-safety:attack:oob-slice-or-bad-mode"]
  bind: serverIdwrCegarMicrosliceCbfSafetyProtocol entry: serverIdwrCegarMicrosliceCbfSafetyEntry
    require_probes: [boundaryKillProbe "server-idwr-cegar-microslice-cbf-safety:bounds", concurrencyKillProbe "server-idwr-cegar-microslice-cbf-safety:p8-storm", goalAttackProbe "server-idwr-cegar-microslice-cbf-safety:goal:geom-lyap-and-cbf-corner", goalAttackProbe "server-idwr-cegar-microslice-cbf-safety:goal:zero-bad-geom-or-neg-cbf", backwardRefuteProbe "server-idwr-cegar-microslice-cbf-safety:attack:bad-geom-or-neg-cbf"]
  bind: compilerAbiCAuditSafetyProtocol entry: compilerAbiCAuditSafetyEntry
    require_probes: [boundaryKillProbe "compiler-abi-c-audit-safety:bounds", concurrencyKillProbe "compiler-abi-c-audit-safety:p8-storm", goalAttackProbe "compiler-abi-c-audit-safety:goal:luts-0ulp-and-cake-corner", goalAttackProbe "compiler-abi-c-audit-safety:goal:zero-fastmath-or-bad-slot", backwardRefuteProbe "compiler-abi-c-audit-safety:attack:fastmath-or-bad-slot"]
  bind: kernelTileCrucibleWaveTimingSafetyProtocol entry: kernelTileCrucibleWaveTimingSafetyEntry
    require_probes: [boundaryKillProbe "kernel-tile-crucible-wave-timing-safety:bounds", concurrencyKillProbe "kernel-tile-crucible-wave-timing-safety:p8-storm", goalAttackProbe "kernel-tile-crucible-wave-timing-safety:goal:presets-6-and-cow-corner", goalAttackProbe "kernel-tile-crucible-wave-timing-safety:goal:zero-bad-iter-or-readback", backwardRefuteProbe "kernel-tile-crucible-wave-timing-safety:attack:bad-iter-or-readback"]
  bind: runtimeEmmuGracefulDrainCheckpointSafetyProtocol entry: runtimeEmmuGracefulDrainCheckpointSafetyEntry
    require_probes: [boundaryKillProbe "runtime-emmu-graceful-drain-checkpoint-safety:bounds", concurrencyKillProbe "runtime-emmu-graceful-drain-checkpoint-safety:p8-storm", goalAttackProbe "runtime-emmu-graceful-drain-checkpoint-safety:goal:states-4-and-seal-corner", goalAttackProbe "runtime-emmu-graceful-drain-checkpoint-safety:goal:zero-neg-epoch-or-forged-seal", backwardRefuteProbe "runtime-emmu-graceful-drain-checkpoint-safety:attack:neg-epoch-or-forged-seal"]
  bind: stdHostCryptoEnsemblePortCapSafetyProtocol entry: stdHostCryptoEnsemblePortCapSafetyEntry
    require_probes: [boundaryKillProbe "std-host-crypto-ensemble-port-cap-safety:bounds", concurrencyKillProbe "std-host-crypto-ensemble-port-cap-safety:p8-storm", goalAttackProbe "std-host-crypto-ensemble-port-cap-safety:goal:slices-2-and-ctr-corner", goalAttackProbe "std-host-crypto-ensemble-port-cap-safety:goal:zero-bad-key-iv-or-empty-dir", backwardRefuteProbe "std-host-crypto-ensemble-port-cap-safety:attack:bad-key-iv-or-empty-dir"]
  bind: serverIdwrOnlineCompactionStressSafetyProtocol entry: serverIdwrOnlineCompactionStressSafetyEntry
    require_probes: [boundaryKillProbe "server-idwr-online-compaction-stress-safety:bounds", concurrencyKillProbe "server-idwr-online-compaction-stress-safety:p8-storm", goalAttackProbe "server-idwr-online-compaction-stress-safety:goal:corpora-4-and-u32-corner", goalAttackProbe "server-idwr-online-compaction-stress-safety:goal:zero-bad-port-or-u32-oob", backwardRefuteProbe "server-idwr-online-compaction-stress-safety:attack:bad-port-or-u32-oob"]
  bind: kernelTileCrucibleCoreSafetyProtocol entry: kernelTileCrucibleCoreSafetyEntry
    require_probes: [boundaryKillProbe "kernel-tile-crucible-core-safety:bounds", concurrencyKillProbe "kernel-tile-crucible-core-safety:p8-storm", goalAttackProbe "kernel-tile-crucible-core-safety:goal:regimes-2-and-cow-corner", goalAttackProbe "kernel-tile-crucible-core-safety:goal:zero-bad-regime-or-nan-meas", backwardRefuteProbe "kernel-tile-crucible-core-safety:attack:bad-regime-or-nan-meas"]
  bind: scenariosConcurrencyControlAtomicSafetyProtocol entry: scenariosConcurrencyControlAtomicSafetyEntry
    require_probes: [boundaryKillProbe "scenarios-concurrency-control-atomic-safety:bounds", concurrencyKillProbe "scenarios-concurrency-control-atomic-safety:p8-storm", goalAttackProbe "scenarios-concurrency-control-atomic-safety:goal:verdicts-3-and-cas-corner", goalAttackProbe "scenarios-concurrency-control-atomic-safety:goal:zero-bad-bound-or-leak", backwardRefuteProbe "scenarios-concurrency-control-atomic-safety:attack:bad-bound-or-leak"]
  bind: runtimeEpistemicAttentionCoreSafetyProtocol entry: runtimeEpistemicAttentionCoreSafetyEntry
    require_probes: [boundaryKillProbe "runtime-epistemic-attention-core-safety:bounds", concurrencyKillProbe "runtime-epistemic-attention-core-safety:p8-storm", goalAttackProbe "runtime-epistemic-attention-core-safety:goal:dims-4-and-anchor-corner", goalAttackProbe "runtime-epistemic-attention-core-safety:goal:zero-neg-blk-or-bad-spec", backwardRefuteProbe "runtime-epistemic-attention-core-safety:attack:neg-blk-or-bad-spec"]
  bind: stdHostHttpPortCapSafetyProtocol entry: stdHostHttpPortCapSafetyEntry
    require_probes: [boundaryKillProbe "std-host-http-port-cap-safety:bounds", concurrencyKillProbe "std-host-http-port-cap-safety:p8-storm", goalAttackProbe "std-host-http-port-cap-safety:goal:slices-2-and-mux-corner", goalAttackProbe "std-host-http-port-cap-safety:goal:zero-bad-bounds-or-closed-rd", backwardRefuteProbe "std-host-http-port-cap-safety:attack:bad-bounds-or-closed-rd"]
  bind: serverEpistemicWireCodecSafetyProtocol entry: serverEpistemicWireCodecSafetyEntry
    require_probes: [boundaryKillProbe "server-epistemic-wire-codec-safety:bounds", concurrencyKillProbe "server-epistemic-wire-codec-safety:p8-storm", goalAttackProbe "server-epistemic-wire-codec-safety:goal:families-6-and-ring-corner", goalAttackProbe "server-epistemic-wire-codec-safety:goal:zero-bad-off-or-overflow", backwardRefuteProbe "server-epistemic-wire-codec-safety:attack:bad-off-or-overflow"]
  bind: kernelTileScheduleObjectsSafetyProtocol entry: kernelTileScheduleObjectsSafetyEntry
    require_probes: [boundaryKillProbe "kernel-tile-schedule-objects-safety:bounds", concurrencyKillProbe "kernel-tile-schedule-objects-safety:p8-storm", goalAttackProbe "kernel-tile-schedule-objects-safety:goal:tiles-4-and-ascent-corner", goalAttackProbe "kernel-tile-schedule-objects-safety:goal:zero-bad-rewrite-or-hazard", backwardRefuteProbe "kernel-tile-schedule-objects-safety:attack:bad-rewrite-or-hazard"]
  bind: reasoningEpochQuorumConsensusSafetyProtocol entry: reasoningEpochQuorumConsensusSafetyEntry
    require_probes: [boundaryKillProbe "reasoning-epoch-quorum-consensus-safety:bounds", concurrencyKillProbe "reasoning-epoch-quorum-consensus-safety:p8-storm", goalAttackProbe "reasoning-epoch-quorum-consensus-safety:goal:invs-10-and-seal-corner", goalAttackProbe "reasoning-epoch-quorum-consensus-safety:goal:zero-subq-or-equiv-admit", backwardRefuteProbe "reasoning-epoch-quorum-consensus-safety:attack:subq-or-equiv-admit"]
}

end Kontinuum.CodeBoundEmpiricalProtocolsExtTwo
