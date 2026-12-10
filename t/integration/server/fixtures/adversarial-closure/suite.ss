;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Fixture Manifest for Kontinuum Adversarial Closure Suites.
;;; Each fixture binds a domain subsystem invariant to its machine-checked
;;; Lean 4 proof, Quint/Apalache specification, and executable E2E case module.

(adversarial-fixture-suite "kontinuum-adversarial-closure"
  (title "Kontinuum DELC-GraphKV & Epistemic Serving Adversarial Closure Fixtures")
  (fixtures
    (fixture "residency-borrow-headroom-epoch-lease"
      (requirement "REQ-DELC-12")
      (domain "residency-guard, memory-governor, delc-jtms-superposition, delc-zero-trust-ensemble, delc-right-affine-algebra")
      (lean-proof "dev/proofs/lean/ResidencyBorrowHeadroomAndEpochLeaseSafety.lean")
      (quint-spec "dev/proofs/quint/residency_borrow_headroom_and_epoch_lease_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/residency-borrow-headroom-epoch-lease.ss")
      (suite-export residency-borrow-headroom-epoch-lease-test))
    (fixture "tenant-revocation-packstore-lineage-pool"
      (requirement "REQ-DELC-15")
      (domain "epistemic-fabric-governor, epistemic-mmu-coordinator, ensemble-peer-tx, lineage-pool, delc-graph-session")
      (lean-proof "dev/proofs/lean/TenantRevocationPackstoreBorrowAndLineagePoolSafety.lean")
      (quint-spec "dev/proofs/quint/tenant_revocation_packstore_borrow_and_lineage_pool_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/tenant-revocation-packstore-lineage-pool.ss")
      (suite-export tenant-revocation-packstore-lineage-pool-test))
    (fixture "mcone-coalescing-continuation-strata-admission"
      (requirement "REQ-DELC-17")
      (domain "hole-dag-effects, continuation-registry, staged-json, epistemic-execution-backbone, decision-head-runtime, moe-strata-engine")
      (lean-proof "dev/proofs/lean/MconeCoalescingContinuationAndStrataAdmissionSafety.lean")
      (quint-spec "dev/proofs/quint/mcone_coalescing_continuation_and_strata_admission_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/mcone-coalescing-continuation-strata-admission.ss")
      (suite-export mcone-coalescing-continuation-strata-admission-test))
    (fixture "lazy-overclock-governance-short-circuit"
      (requirement "REQ-DELC-18")
      (domain "lazy-overclock, frontier-governance, short-circuit-serving, scheduler-credit, dual-slot-pipeline, epistemic-frame-scheduler")
      (lean-proof "dev/proofs/lean/LazyOverclockGovernanceAndShortCircuitServingSafety.lean")
      (quint-spec "dev/proofs/quint/lazy_overclock_governance_and_short_circuit_serving_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/lazy-overclock-governance-short-circuit.ss")
      (suite-export lazy-overclock-governance-short-circuit-test))
    (fixture "graceful-drain-quorum-rollback-epistemic-guard"
      (requirement "REQ-DELC-20")
      (domain "graceful-drain-checkpoint, cluster-quorum-failover, rollback-engine, probationary-distiller, mcone-hole-mop, vsync-wave-guard, online-cut-policy")
      (lean-proof "dev/proofs/lean/GracefulDrainQuorumRollbackAndEpistemicGuardSafety.lean")
      (quint-spec "dev/proofs/quint/graceful_drain_quorum_rollback_and_epistemic_guard_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/graceful-drain-quorum-rollback-epistemic-guard.ss")
      (suite-export graceful-drain-quorum-rollback-epistemic-guard-test))
    (fixture "bitemporal-evidence-lineage-audit-mesh-quota"
      (requirement "REQ-DELC-22")
      (domain "temporal-causality/store, evidence/store, lineage/lineage-registry, audit-chain-policy-reload, distributed-handoff-mesh, observability-quota-drain")
      (lean-proof "dev/proofs/lean/BitemporalEvidenceLineageAuditMeshQuotaSafety.lean")
      (quint-spec "dev/proofs/quint/bitemporal_evidence_lineage_audit_mesh_quota_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/bitemporal-evidence-lineage-audit-mesh-quota.ss")
      (suite-export bitemporal-evidence-lineage-audit-mesh-quota-test))
    (fixture "causal-ir-think-mcone-proof-serving-span"
      (requirement "REQ-DELC-23")
      (domain "temporal-causality/causal-ir-kernel, temporal-causality/think-stream, actor-protocol/mcone-hole-actor, delimited-control/proof-ledger, http-plane/emmu-unified-serving-plane, http-plane/turn-span-compiler")
      (lean-proof "dev/proofs/lean/CausalIrThinkMconeProofServingSpanSafety.lean")
      (quint-spec "dev/proofs/quint/causal_ir_think_mcone_proof_serving_span_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/causal-ir-think-mcone-proof-serving-span.ss")
      (suite-export causal-ir-think-mcone-proof-serving-span-test))
    (fixture "federated-evolution-capacity-champion-wire-gossip"
      (requirement "REQ-DELC-24")
      (domain "evolution/capacity-rebalance, evolution/regime-champion-memory, evolution/ensemble-federation, evolution/ensemble-wire, evolution/gossip-scoring, evolution/federated-strategy-gossip")
      (lean-proof "dev/proofs/lean/FederatedEvolutionCapacityChampionWireGossipSafety.lean")
      (quint-spec "dev/proofs/quint/federated_evolution_capacity_champion_wire_gossip_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/federated-evolution-capacity-champion-wire-gossip.ss")
      (suite-export federated-evolution-capacity-champion-wire-gossip-test))
    (fixture "single-machine-dual-track-residency"
      (requirement "REQ-DELC-26")
      (domain "emmu-kv/host-os-probe, residency-guard/memory-floor-governor, residency-guard/dual-track-residency-plan, kv-tiering-plane/memory-governor, http-plane/causal-ir-serving-metal, http-plane/decision-head-runtime, http-plane/single-machine-residency-bootstrap")
      (lean-proof "dev/proofs/lean/SingleMachineDualTrackResidencySafety.lean")
      (quint-spec "dev/proofs/quint/single_machine_dual_track_residency_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/single-machine-dual-track-residency.ss")
      (suite-export single-machine-dual-track-residency-test))
    (fixture "lazy-expert-hot-reload-and-single-active-switch"
      (requirement "REQ-DELC-28")
      (domain "emmu-kv/lazy-expert-hot-reload, emmu-kv/lazy-model-extents, emmu-kv/layer-slice-extents, emmu-kv/moe-strata-engine, residency/expert-mixin, residency/stratum-lazy-loader, residency-guard/single-active-track-switcher, kv-tiering-plane/moe-strata-cache, http-plane/single-machine-residency-bootstrap")
      (lean-proof "dev/proofs/lean/LazyExpertHotReloadAndSingleActiveSwitchSafety.lean")
      (quint-spec "dev/proofs/quint/lazy_expert_hot_reload_and_single_active_switch_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/lazy-expert-hot-reload-and-single-active-switch.ss")
      (suite-export lazy-expert-hot-reload-and-single-active-switch-test))
    (fixture "residency-low-memory-substrate"
      (requirement "REQ-DELC-30")
      (domain "residency/emmu-slab-demotion-governor, residency/policy-metal-async-bridge, residency/cadence-orchestrator, residency/quantized-delta-strata, residency/peft-adapter-bundle, residency/delta-strata-safetensors, residency/latent-thought-graft-bridge, residency/cluster-overclock-planner")
      (lean-proof "dev/proofs/lean/ResidencyLowMemorySubstrateSafety.lean")
      (quint-spec "dev/proofs/quint/residency_low_memory_substrate_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/residency-low-memory-substrate.ss")
      (suite-export residency-low-memory-substrate-test))
    (fixture "mixed-precision-moe-and-cross-plane-arbitrage"
      (requirement "REQ-DELC-32")
      (domain "residency/mixed-precision-expert-pool, residency/cross-plane-memory-arbitrage, residency/moe-exfold-tripath, residency/pressure-adaptive-strata, residency/lookahead-moe-routing-probe, residency/lowbit-emmu-slab-codec, residency/expert-mixin")
      (lean-proof "dev/proofs/lean/MixedPrecisionArbitrageSafety.lean")
      (quint-spec "dev/proofs/quint/mixed_precision_arbitrage_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/mixed-precision-moe-and-cross-plane-arbitrage.ss")
      (suite-export mixed-precision-moe-and-cross-plane-arbitrage-test))
    (fixture "hybrid-offload-bitplane-and-hadamard-subbit"
      (requirement "REQ-DELC-34")
      (domain "residency/hybrid-compute-offload-router, residency/hadamard-subbit-codec, idwr-mesh/bitplane-pager, idwr-mesh/predictive-pager, kv-tiering-plane/moe-strata-cache, http-plane/single-machine-residency-bootstrap")
      (lean-proof "dev/proofs/lean/HybridOffloadBitplaneSubbitSafety.lean")
      (quint-spec "dev/proofs/quint/hybrid_offload_bitplane_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/hybrid-offload-bitplane-and-hadamard-subbit.ss")
      (suite-export hybrid-offload-bitplane-and-hadamard-subbit-test))
    (fixture "live-hotpath-low-memory-closure"
      (requirement "REQ-DELC-36")
      (domain "residency/cold-kv-subbit-compactor, residency/hybrid-compute-offload-router, kv-tiering-plane/memory-governor, kv-tiering-plane/moe-strata-cache, scheduler-plane/live-kbp-bilinear-decoder, http-plane/single-machine-residency-bootstrap")
      (lean-proof "dev/proofs/lean/LiveHotpathLowMemoryClosureSafety.lean")
      (quint-spec "dev/proofs/quint/live_hotpath_lowmem_closure_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/live-hotpath-low-memory-closure.ss")
      (suite-export live-hotpath-low-memory-closure-test))
    (fixture "active-dram-fabric"
      (requirement "REQ-DELC-38")
      (domain "residency/active-dram-fabric, residency/dram-double-buffer-streamer, residency/lane-actuators, kv-tiering-plane/kv-offload, kv-tiering-plane/kv-tiering, kv-tiering-plane/memory-governor, http-plane/single-machine-residency-bootstrap")
      (lean-proof "dev/proofs/lean/ActiveDramFabricSafety.lean")
      (quint-spec "dev/proofs/quint/active_dram_fabric_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/active-dram-fabric.ss")
      (suite-export active-dram-fabric-test))
    (fixture "compositional-shadow-dram"
      (requirement "REQ-DELC-40")
      (domain "residency/dram-compositional-frame-fabric, residency/dram-tier-cascade-coordinator, emmu-kv/tier-dram-bank, kv-tiering-plane/kv-slice-worker, kv-tiering-plane/kv-offload, kv-tiering-plane/kv-tiering, kv-tiering-plane/kv-disk-store, kv-tiering-plane/memory-governor, http-plane/single-machine-residency-bootstrap")
      (lean-proof "dev/proofs/lean/CompositionalShadowDramSafety.lean")
      (quint-spec "dev/proofs/quint/compositional_shadow_dram_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/compositional-shadow-dram.ss")
      (suite-export compositional-shadow-dram-test))
    (fixture "metal-shadow-anchor-convergence"
      (requirement "REQ-DELC-43")
      (domain "residency/metal-shadow-anchor-bridge, residency-guard/adaptive-circuit-breaker, scheduler-plane/residency-wave-guard, http-plane/metal-graph-span-bridge, http-plane/metal-span-wave-actuator, kv-tiering-plane/memory-governor, http-plane/single-machine-residency-bootstrap")
      (lean-proof "dev/proofs/lean/MetalShadowAnchorSafety.lean")
      (quint-spec "dev/proofs/quint/metal_shadow_anchor_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/metal-shadow-anchor-convergence.ss")
      (suite-export metal-shadow-anchor-convergence-test))
    (fixture "dual-track-serving-closure"
      (requirement "REQ-DELC-45")
      (domain "residency/dual-track-orchestrator, residency-guard/dual-track-residency-plan, residency-guard/single-active-track-switcher, http-plane/http-five-tier-router, http-plane/causal-ir-serving-metal, http-plane/decision-head-runtime, kv-tiering-plane/memory-governor, http-plane/single-machine-residency-bootstrap")
      (lean-proof "dev/proofs/lean/DualTrackServingClosureSafety.lean")
      (quint-spec "dev/proofs/quint/dual_track_serving_closure_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/dual-track-serving-closure.ss")
      (suite-export dual-track-serving-closure-test))
    (fixture "serving-convergence-closure"
      (requirement "REQ-DELC-46")
      (domain "residency/serving-convergence-coordinator, decode/gdn-lineage-pool, http-plane/causal-ir-serving-state, http-plane/decision-head-eval, http-plane/turn-span-compiler, scheduler-plane/serve-egress-mailbox, idwr-mesh/full-rt-span-bridge")
      (lean-proof "dev/proofs/lean/ServingConvergenceClosureSafety.lean")
      (quint-spec "dev/proofs/quint/serving_convergence_closure_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/serving-convergence-closure.ss")
      (suite-export serving-convergence-closure-test))
    (fixture "post-bandwidth-zero-legacy"
      (requirement "REQ-DELC-48")
      (domain "residency/post-bandwidth-wave-arbiter, scheduler-plane/scheduler-core, scheduler-plane/scheduler-admission, scheduler-plane/scheduler-wave-exec, scheduler-plane/scheduler-ingress-admit, scheduler-plane/post-bandwidth-live-bridge, http-plane/kontinuum-serve, http-plane/turn-span-compiler, http-plane/decision-head-eval, http-plane/decision-head-adapter, idwr-mesh/paged-multiturn-bank")
      (lean-proof "dev/proofs/lean/PostBandwidthZeroLegacySafety.lean")
      (quint-spec "dev/proofs/quint/post_bandwidth_zero_legacy_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/post-bandwidth-zero-legacy.ss")
      (suite-export post-bandwidth-zero-legacy-test))
    (fixture "wave-horizon-zero-legacy"
      (requirement "REQ-DELC-49")
      (domain "residency/wave-horizon-governor, scheduler-plane/residency-wave-guard, scheduler-plane/causal-dispatch, scheduler-plane/prefill-coalescer, scheduler-plane/hw-calibration, speculative-plane/self-spec-core, speculative-plane/self-spec, speculative-plane/self-spec-coalesced, speculative-plane/spec-decode-step, speculative-plane/spec-batch, kv-tiering-plane/kv-offload, kv-tiering-plane/kv-tiering, kv-tiering-plane/memory-governor")
      (lean-proof "dev/proofs/lean/WaveHorizonZeroLegacySafety.lean")
      (quint-spec "dev/proofs/quint/wave_horizon_zero_legacy_spec.qnt")
      (case-file "t/integration/server/fixtures/adversarial-closure/cases/wave-horizon-zero-legacy.ss")
      (suite-export wave-horizon-zero-legacy-test))))
