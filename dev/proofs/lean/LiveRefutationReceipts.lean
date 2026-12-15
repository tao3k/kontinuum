-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Machine-generated live real-code refutation receipts.
-- Regenerate via `leanpoo-verify --refute-suite ... --emit-receipts ...`.

import LeanPoo.Functional.EmpiricalRefutation
import LeanPoo.Object.CodeBoundModule
import LeanPoo.Object.CodeContractSyntax

namespace Kontinuum.LiveRefutationReceipts

open LeanPoo.Functional.EmpiricalRefutation
open LeanPoo.Object
open LeanPoo.Object.CodeContractSyntax
def_live_receipt ascentFederatedLineageOracle "ascent-federated-lineage-oracle"
  sources: ["reasoning/lineage/ascent-lineage-oracle.ss" @@ "db40dcb5433b9aafb2a140f260977b64"]
  spec:    ("dev/proofs/quint/ascent-federated-lineage-governance-atomic-hydration-and-oracle-hardening/ascent_federated_lineage_governance_atomic_hydration_and_oracle_hardening.qnt" @@ "944d63ca719125b95074b8e73da23750")
  oracle:  ("t/yanxu/Reasoning/lineage/ascent-lineage-oracle-pure-pbt-test.ss" @@ "1af474581d5a38e1613d647584a28ba3")
  digest:  "02840a13b40e554b22f592ae6dbae427"
  probes:  [conformanceProbe "ascent-federated-lineage-oracle:itf-conformance", faultKillProbe "ascent-federated-lineage-oracle:non-vacuity-fault-kill", algebraicLawRefuteProbe "ascent-federated-lineage-oracle:attack:ascent-lineage-multihop-smuggling-and-cycle-counterexample", goalAttackProbe "ascent-federated-lineage-oracle:goal:ascent-federated-lineage-governance-master-safety", goalAttackProbe "ascent-federated-lineage-oracle:goal:ascent-federated-lineage-promote-and-seq-corner", conformanceProbe "ascent-federated-lineage-oracle:quint-loader-check"]

def_live_receipt bitemporalCausalIrAdversarial "bitemporal-causal-ir-adversarial"
  sources: ["reasoning/temporal-causality/causal-ir-kernel.ss" @@ "2490f4e92c3d316f873d540cd856b8ae", "reasoning/temporal-causality/causal-dag-planner.ss" @@ "10cabe3cd0dc2efbbabe9d187535338a"]
  spec:    ("dev/proofs/quint/bitemporal-causal-ir/bitemporal_causal_ir_spec.qnt" @@ "95bf974b9d437f0cdb54fe950a9fc168")
  oracle:  ("t/yanxu/Reasoning/bitemporal-causal-ir-adversarial-test.ss" @@ "5b22050e524c7457f293149fb0cb683a")
  digest:  "229b3caa2ecd6b60e26e9ba8dfa95158"
  probes:  [conformanceProbe "bitemporal-causal-ir-adversarial:itf-conformance", faultKillProbe "bitemporal-causal-ir-adversarial:non-vacuity-fault-kill", goalAttackProbe "bitemporal-causal-ir-adversarial:goal:bitemporal-causal-ir-master-safety", goalAttackProbe "bitemporal-causal-ir-adversarial:goal:hostile-neuro-or-spoof-corner", conformanceProbe "bitemporal-causal-ir-adversarial:quint-loader-check"]

def_live_receipt bitemporalFederatedLineage "bitemporal-federated-lineage"
  sources: ["reasoning/lineage/federated-lineage.ss" @@ "ad32650ad71e805eafb7fb795ebddfd5"]
  spec:    ("dev/proofs/quint/bitemporal_evidence_lineage_audit_mesh_quota_spec.qnt" @@ "eb3a9cec31807b093b34a6a6214e76f2")
  oracle:  ("t/yanxu/Reasoning/lineage/federated-lineage-pure-pbt-test.ss" @@ "ed1db1d9e4d9a150979d1ddec6e7d9c7")
  digest:  "6b3612fbc21794e8641dca952a724278"
  probes:  [conformanceProbe "bitemporal-federated-lineage:itf-conformance", faultKillProbe "bitemporal-federated-lineage:non-vacuity-fault-kill", algebraicLawRefuteProbe "bitemporal-federated-lineage:attack:federated-lineage-tampered-digest-and-frozen-slot-counterexample", goalAttackProbe "bitemporal-federated-lineage:goal:bitemporal-lineage-audit-and-quota-corner", goalAttackProbe "bitemporal-federated-lineage:goal:bitemporal-lineage-audit-master-safety", conformanceProbe "bitemporal-federated-lineage:quint-loader-check"]

def_live_receipt epistemicBpatUnifiedCoordinator "epistemic-bpat-unified-coordinator"
  sources: ["reasoning/temporal-causality/epistemic-bpat-unified-coordinator.ss" @@ "5a17ca92d0047bdd7118772cd42eb8f5"]
  spec:    ("dev/proofs/quint/inference-context-system/ics_unified_beyond_bandwidth_closure_spec.qnt" @@ "6d3e377e650c9cf1de56173fe94ae092")
  oracle:  ("t/yanxu/Reasoning/temporal-causality/epistemic-bpat-unified-coordinator-pure-pbt-test.ss" @@ "ef6c2672745ba3153ee21ba7ea653791")
  digest:  "f2161c3018b216b1d0bcc4fd058bc0ba"
  probes:  [conformanceProbe "epistemic-bpat-unified-coordinator:itf-conformance", faultKillProbe "epistemic-bpat-unified-coordinator:non-vacuity-fault-kill", optimizationRefuteProbe "epistemic-bpat-unified-coordinator:attack:unified-bpat-unconfined-moe-and-crossmodel-counterexample", goalAttackProbe "epistemic-bpat-unified-coordinator:goal:unified-beyond-bandwidth-fanout-hydration-and-wave-corner", goalAttackProbe "epistemic-bpat-unified-coordinator:goal:unified-beyond-bandwidth-master-safety", conformanceProbe "epistemic-bpat-unified-coordinator:quint-loader-check"]

def_live_receipt epistemicCausalCutAdmission "epistemic-causal-cut-admission"
  sources: ["reasoning/temporal-causality/epistemic-causal-cut.ss" @@ "b8afc1beafd89df60e6cb69499a8405d", "reasoning/temporal-causality/epistemic-causal-admission-gate.ss" @@ "484ecda3c014bf4fece495fdbebe30ea"]
  spec:    ("dev/proofs/quint/inference-context-system/ics_epistemic_causal_cut_admission_spec.qnt" @@ "20898fcb85b9ec6e17a41e104d78449a")
  oracle:  ("t/yanxu/Reasoning/temporal-causality/epistemic-causal-cut-admission-pure-pbt-test.ss" @@ "cad557ff59532a9868f3f0237af5dc25")
  digest:  "b75e33ccf1ed1234ad30447142f25abc"
  probes:  [conformanceProbe "epistemic-causal-cut-admission:itf-conformance", faultKillProbe "epistemic-causal-cut-admission:non-vacuity-fault-kill", optimizationRefuteProbe "epistemic-causal-cut-admission:attack:causal-cut-naive-recency-counterexample", goalAttackProbe "epistemic-causal-cut-admission:goal:epistemic-causal-cut-admission-safety", goalAttackProbe "epistemic-causal-cut-admission:goal:epistemic-causal-cut-linearized-corner", conformanceProbe "epistemic-causal-cut-admission:quint-loader-check"]

def_live_receipt epistemicContextDrafter "epistemic-context-drafter"
  sources: ["reasoning/temporal-causality/epistemic-context-drafter.ss" @@ "d49b835058fc4b68326811e7176dd2ad"]
  spec:    ("dev/proofs/quint/inference-context-system/ics_base_single_stream_bpat_draft_spec.qnt" @@ "038c8c5f78ff0a63db225f582e651938")
  oracle:  ("t/yanxu/Reasoning/temporal-causality/epistemic-context-drafter-pure-pbt-test.ss" @@ "8ce16af8ff64f8e1b3576c8c01ce311a")
  digest:  "c413de32fff8eafadb1f1a292c1fafb3"
  probes:  [conformanceProbe "epistemic-context-drafter:itf-conformance", faultKillProbe "epistemic-context-drafter:non-vacuity-fault-kill", algebraicLawRefuteProbe "epistemic-context-drafter:attack:epistemic-drafter-zombie-crossmodel-counterexample", goalAttackProbe "epistemic-context-drafter:goal:bpat-epistemic-draft-master-safety", goalAttackProbe "epistemic-context-drafter:goal:bpat-runway-and-epistemic-draft-corner", conformanceProbe "epistemic-context-drafter:quint-loader-check"]

def_live_receipt epistemicDeltaCompactionFocal "epistemic-delta-compaction-focal"
  sources: ["reasoning/temporal-causality/epistemic-compaction-focal-policy.ss" @@ "7a6a5ec1e70f2768f9d5c831e20b986b"]
  spec:    ("dev/proofs/quint/inference-context-system/ics_delta_compaction_focal_isolation_spec.qnt" @@ "cd7ef5178c65625337c7baef119b5b7b")
  oracle:  ("t/yanxu/Reasoning/temporal-causality/epistemic-compaction-focal-pure-pbt-test.ss" @@ "0c08a2bce1d2a8a134a65d91f78453b1")
  digest:  "41df70afa1fb418e6c70075caaa8c9fe"
  probes:  [conformanceProbe "epistemic-delta-compaction-focal:itf-conformance", faultKillProbe "epistemic-delta-compaction-focal:non-vacuity-fault-kill", optimizationRefuteProbe "epistemic-delta-compaction-focal:attack:delta-compaction-naive-uncompacted-and-bleed-counterexample", goalAttackProbe "epistemic-delta-compaction-focal:goal:ics-delta-compaction-and-super-focal-corner", goalAttackProbe "epistemic-delta-compaction-focal:goal:ics-delta-compaction-focal-master-safety", conformanceProbe "epistemic-delta-compaction-focal:quint-loader-check"]

def_live_receipt epistemicDeltaSedimentHolo "epistemic-delta-sediment-holo"
  sources: ["reasoning/temporal-causality/epistemic-delta-sediment-policy.ss" @@ "ca80d3cc86e632d2ecde5325b1754006"]
  spec:    ("dev/proofs/quint/inference-context-system/ics_delta_chunk_interwave_holo_spec.qnt" @@ "d2a36d93ce40cb4443dfbbb7e09891e2")
  oracle:  ("t/yanxu/Reasoning/temporal-causality/epistemic-delta-sediment-policy-pure-pbt-test.ss" @@ "625082691b1f302f7c6dd6fd0887cb96")
  digest:  "c5fa253f37906e8a4bbbee94aa27af68"
  probes:  [conformanceProbe "epistemic-delta-sediment-holo:itf-conformance", faultKillProbe "epistemic-delta-sediment-holo:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "epistemic-delta-sediment-holo:attack:delta-sediment-historical-rewrite-and-cross-tenant-counterexample", goalAttackProbe "epistemic-delta-sediment-holo:goal:delta-sediment-interwave-and-endogenous-corner", goalAttackProbe "epistemic-delta-sediment-holo:goal:delta-sediment-interwave-master-safety", conformanceProbe "epistemic-delta-sediment-holo:quint-loader-check"]

def_live_receipt epistemicMemoryBeliefRevision "epistemic-memory-belief-revision"
  sources: ["reasoning/temporal-causality/epistemic-memory-belief-revision.ss" @@ "5a8a78bdac3c41471d44858ad28f3d08"]
  spec:    ("dev/proofs/quint/inference-context-system/ics_temporal_entropy_memory_evolution_spec.qnt" @@ "500276b7b474c0f09e795f52713ddc68")
  oracle:  ("t/yanxu/Reasoning/temporal-causality/epistemic-memory-belief-revision-pure-pbt-test.ss" @@ "63836c625be6bb89dc5c2de024e85884")
  digest:  "9b88073792dff8cb9ed2c8fb049706f2"
  probes:  [conformanceProbe "epistemic-memory-belief-revision:itf-conformance", faultKillProbe "epistemic-memory-belief-revision:non-vacuity-fault-kill", optimizationRefuteProbe "epistemic-memory-belief-revision:attack:memory-blind-overdelete-counterexample", goalAttackProbe "epistemic-memory-belief-revision:goal:memory-dred-heal-and-alt-preserve-corner", goalAttackProbe "epistemic-memory-belief-revision:goal:temporal-entropy-memory-evolution-safety", conformanceProbe "epistemic-memory-belief-revision:quint-loader-check"]

def_live_receipt epistemicMvccSexprInterlock "epistemic-mvcc-sexpr-interlock"
  sources: ["reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock.ss" @@ "9b58ade4425e35f50cae106c097e70f2", "reasoning/temporal-causality/epistemic-graph-search-index.ss" @@ "d693089448da5e3d0af7d26df13c19a5"]
  spec:    ("dev/proofs/quint/inference-context-system/ics_org_sexpr_lateral_mvcc_mcone_spec.qnt" @@ "0409d646b1701857a11ba4b92b79b4cc")
  oracle:  ("t/yanxu/Reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock-pure-pbt-test.ss" @@ "10d8f145878efd2092397a36a8fa462f")
  digest:  "1b2bdbe79ee5b1ecb00b84c07af2cd85"
  probes:  [conformanceProbe "epistemic-mvcc-sexpr-interlock:itf-conformance", faultKillProbe "epistemic-mvcc-sexpr-interlock:non-vacuity-fault-kill", algebraicLawRefuteProbe "epistemic-mvcc-sexpr-interlock:attack:mvcc-whatif-committed-leak-counterexample", goalAttackProbe "epistemic-mvcc-sexpr-interlock:goal:mvcc-lateral-witness-and-whatif-skip-corner", goalAttackProbe "epistemic-mvcc-sexpr-interlock:goal:org-sexpr-lateral-mvcc-mcone-safety", conformanceProbe "epistemic-mvcc-sexpr-interlock:quint-loader-check"]

def_live_receipt epistemicScaleFreeClosure "epistemic-scale-free-closure"
  sources: ["reasoning/temporal-causality/epistemic-scale-free-closure-policy.ss" @@ "09778e437e8bb33f56ebf4bf792643b5"]
  spec:    ("dev/proofs/quint/inference-context-system/ics_scale_free_autonomous_closure_spec.qnt" @@ "95c82e2438d6ff1d1e5c3079f242a29e")
  oracle:  ("t/yanxu/Reasoning/temporal-causality/epistemic-scale-free-closure-policy-pure-pbt-test.ss" @@ "5f057cb72ac67517a99369eaea452873")
  digest:  "f063a60634e640a7ec921c69347ee4e7"
  probes:  [conformanceProbe "epistemic-scale-free-closure:itf-conformance", faultKillProbe "epistemic-scale-free-closure:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "epistemic-scale-free-closure:attack:scale-free-calm-floor-breach-and-full-manifest-counterexample", goalAttackProbe "epistemic-scale-free-closure:goal:scale-free-autonomous-closure-master-safety", goalAttackProbe "epistemic-scale-free-closure:goal:scale-free-cold-boot-entropy-and-mcone-corner", conformanceProbe "epistemic-scale-free-closure:quint-loader-check"]

def_live_receipt epistemicSedimentationGraphar "epistemic-sedimentation-graphar"
  sources: ["reasoning/temporal-causality/epistemic-micro-graphar.ss" @@ "90dc225a51197e35f1bc9f20c3724f9e", "reasoning/temporal-causality/epistemic-sediment-lifecycle.ss" @@ "1c56083614df14443de6b210a2495c6b"]
  spec:    ("dev/proofs/quint/inference-context-system/ics_epistemic_sediment_graphar_spec.qnt" @@ "72a2f378cdddb3ffcfaa2051a6254d6c")
  oracle:  ("t/yanxu/Reasoning/temporal-causality/epistemic-graphar-sediment-dred-pbt-test.ss" @@ "193bbf3d660fe8c698a56626b160355b")
  digest:  "53d8a19e6a4d60e82b4f3c13a07117b4"
  probes:  [conformanceProbe "epistemic-sedimentation-graphar:itf-conformance", faultKillProbe "epistemic-sedimentation-graphar:non-vacuity-fault-kill", optimizationRefuteProbe "epistemic-sedimentation-graphar:attack:sediment-naive-ttl-eviction", goalAttackProbe "epistemic-sedimentation-graphar:goal:epistemic-sediment-rebuilds-corner", goalAttackProbe "epistemic-sedimentation-graphar:goal:epistemic-sedimentation-graphar-safety", conformanceProbe "epistemic-sedimentation-graphar:quint-loader-check"]

def_live_receipt lineageEvidenceCausalQuality "lineage-evidence-causal-quality"
  sources: ["reasoning/temporal-causality/causal-cert-verifier.ss" @@ "6824ff7f3c3775869df8d4e489432a47", "reasoning/evidence/confidence-gradient.ss" @@ "b1734d5f45702c19e224c3ca865df199", "reasoning/lineage/causal-lineage-bridge.ss" @@ "6dc541d8a0f6026caba72f1cfa55a1a8"]
  spec:    ("dev/proofs/quint/lineage_evidence_causal_quality_spec.qnt" @@ "a08c70b350d071e3e10ff29fe74f6904")
  oracle:  ("t/yanxu/Reasoning/temporal-causality/lineage-causal-quality-pareto-pbt-test.ss" @@ "0c8ea2f69248eaf0f7c5a9d40610c94f")
  digest:  "45fec9a9d2d9f832d9677d949c0393b5"
  probes:  [conformanceProbe "lineage-evidence-causal-quality:itf-conformance", faultKillProbe "lineage-evidence-causal-quality:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "lineage-evidence-causal-quality:attack:pareto-goodhart-rank0", goalAttackProbe "lineage-evidence-causal-quality:goal:causal-quality-milestone-corner", goalAttackProbe "lineage-evidence-causal-quality:goal:lineage-evidence-causal-quality-safety", conformanceProbe "lineage-evidence-causal-quality:quint-loader-check"]

def_live_receipt longHorizonLineageCoordinator "long-horizon-lineage-coordinator"
  sources: ["reasoning/lineage/long-horizon-coordinator.ss" @@ "fc7f3a80642e59fd206e3261827bc6a3"]
  spec:    ("dev/proofs/quint/long_horizon_lineage_causal_collapse_spec.qnt" @@ "27da26c417ba6a8dfddf3a6887659e85")
  oracle:  ("t/yanxu/Reasoning/lineage/long-horizon-coordinator-test.ss" @@ "f37761a2a42d17614c02c141e97339d4")
  digest:  "4c3208af9e2a498e0344b735b026ccc5"
  probes:  [conformanceProbe "long-horizon-lineage-coordinator:itf-conformance", faultKillProbe "long-horizon-lineage-coordinator:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "long-horizon-lineage-coordinator:attack:long-horizon-flat-unsealed-drift-and-dead-branch-counterexample", goalAttackProbe "long-horizon-lineage-coordinator:goal:long-horizon-lineage-master-safety", goalAttackProbe "long-horizon-lineage-coordinator:goal:long-horizon-lineage-seal-and-excise-corner", conformanceProbe "long-horizon-lineage-coordinator:quint-loader-check"]

def_live_receipt physicalGrapharWorklistDred "physical-graphar-worklist-dred"
  sources: ["reasoning/temporal-causality/epistemic-worklist-dred.ss" @@ "655b4d6d73ab57bd391c4af7038fdd8b", "reasoning/temporal-causality/epistemic-micro-graphar-codec.ss" @@ "cd4b09f625f0eedd8ad960e761ad14ab"]
  spec:    ("dev/proofs/quint/inference-context-system/ics_physical_graphar_worklist_dred_spec.qnt" @@ "70da6f1cfbf61888ad71640e341e4e14")
  oracle:  ("t/yanxu/Reasoning/temporal-causality/epistemic-graphar-sediment-dred-pbt-test.ss" @@ "193bbf3d660fe8c698a56626b160355b")
  digest:  "fe93124dcdc8a56422b9f9828d908e37"
  probes:  [conformanceProbe "physical-graphar-worklist-dred:itf-conformance", faultKillProbe "physical-graphar-worklist-dred:non-vacuity-fault-kill", algebraicLawRefuteProbe "physical-graphar-worklist-dred:attack:worklist-dred-cyclic-zombie", goalAttackProbe "physical-graphar-worklist-dred:goal:physical-graphar-worklist-dred-safety", goalAttackProbe "physical-graphar-worklist-dred:goal:worklist-dred-reboot-corner", conformanceProbe "physical-graphar-worklist-dred:quint-loader-check"]

def_live_receipt protoAscentTcDynamicDsl "proto-ascent-tc-dynamic-dsl"
  sources: ["reasoning/evidence/proto-slot-slab.ss" @@ "fc8cc9d3b5b22538959c26d02671ac2b", "reasoning/evidence/proto-ascent-dsl.ss" @@ "21eb066e4e7f3b81f9815732beec0ce6"]
  spec:    ("dev/proofs/quint/proto_ascent_tc_dynamic_prototype_spec.qnt" @@ "86c9b045ccfb6ef2d94002000d2c088b")
  oracle:  ("t/yanxu/Reasoning/proto-ascent-tc-dynamic-dsl-test.ss" @@ "a7861032b8db10dd5787545d83178092")
  digest:  "c30093de1322d5b477fb02ef0fb434a9"
  probes:  [conformanceProbe "proto-ascent-tc-dynamic-dsl:itf-conformance", faultKillProbe "proto-ascent-tc-dynamic-dsl:non-vacuity-fault-kill", optimizationRefuteProbe "proto-ascent-tc-dynamic-dsl:attack:proto-ascent-bloom-and-self-endorsement", goalAttackProbe "proto-ascent-tc-dynamic-dsl:goal:proto-ascent-master-invariants", conformanceProbe "proto-ascent-tc-dynamic-dsl:quint-loader-check"]

def_live_receipt reasoningEpistemicSync "reasoning-epistemic-sync"
  sources: ["reasoning/evolution/reasoning-sync-governor.ss" @@ "a1307368941c72209f9cc92d67fd9f6e", "reasoning/evolution/wave-window-meter.ss" @@ "70c9a3e7c3f9a4602d8d3c3491c29bf8", "reasoning/evolution/self-evolution-loop.ss" @@ "7fffd6c7700ea701561f0cd0ae98a77f"]
  spec:    ("dev/proofs/quint/reasoning_epistemic_sync_spec.qnt" @@ "e293efeebdd19517a97de45a3ce959ab")
  oracle:  ("t/conformance/reasoning-epistemic-sync-itf-conformance.ss" @@ "2aac62cc30521f97d439bd5250a728f7")
  digest:  "24bc6b15fdf80f691075d6baec4c897c"
  probes:  [conformanceProbe "reasoning-epistemic-sync:itf-conformance", faultKillProbe "reasoning-epistemic-sync:non-vacuity-fault-kill", concurrencyKillProbe "reasoning-epistemic-sync:concurrent-daemon-drain-and-wave-meter", boundaryKillProbe "reasoning-epistemic-sync:fail-closed-gates-and-peer-reserve"]

def_live_receipt thinkRiskConformalSemiring "think-risk-conformal-semiring"
  sources: ["reasoning/temporal-causality/think-risk-semiring.ss" @@ "7c3cd4f6f9c2d6c0e5f646ed8a145ad8"]
  spec:    ("dev/proofs/quint/epistemic-mvcc-three-axioms/epistemic_mvcc_three_axioms.qnt" @@ "0f25fab3ad44085f9786521e9309cfa3")
  oracle:  ("t/yanxu/Reasoning/temporal-causality/think-risk-semiring-pure-pbt-test.ss" @@ "cda051223abb509ef4c95df03702d98e")
  digest:  "beacdfaf999cb030634444f8116e367d"
  probes:  [conformanceProbe "think-risk-conformal-semiring:itf-conformance", faultKillProbe "think-risk-conformal-semiring:non-vacuity-fault-kill", algebraicLawRefuteProbe "think-risk-conformal-semiring:attack:conformal-semiring-naive-max-risk-dogmatic-halt-counterexample", goalAttackProbe "think-risk-conformal-semiring:goal:conformal-semiring-cegar-and-epoch-corner", goalAttackProbe "think-risk-conformal-semiring:goal:conformal-semiring-three-axioms-master-safety", conformanceProbe "think-risk-conformal-semiring:quint-loader-check"]

def_live_receipt globalAtomicCellZeroRawBox "global-atomic-cell-zero-raw-box"
  sources: ["runtime/continuation/features/dag-effects/effects.ss" @@ "6535e205256c5e2567042e2384dd4703", "runtime/inference-engine/dtype-bridge.ss" @@ "ae9ecdb0276a536d6dafd3296edd93d5"]
  spec:    ("dev/proofs/quint/global_atomic_cell_zero_raw_box_safety_spec.qnt" @@ "8a41dd8e84b353df7d6b838068d3019c")
  oracle:  ("t/conformance/global-atomic-cell-zero-raw-box-itf-conformance.ss" @@ "4a4fc00ea8669fccb931cfa0c32fbcac")
  digest:  "e3cd35b21ddfcba9afcc46f609780f3a"
  probes:  [conformanceProbe "global-atomic-cell-zero-raw-box:itf-conformance", faultKillProbe "global-atomic-cell-zero-raw-box:non-vacuity-fault-kill", backwardRefuteProbe "global-atomic-cell-zero-raw-box:attack:raw-box-aux-thunk-double-invoke-race", concurrencyKillProbe "global-atomic-cell-zero-raw-box:concurrent-aux-swap-and-children-branch-storm", boundaryKillProbe "global-atomic-cell-zero-raw-box:dag-effects-dtype-bridge-and-hybrid-wave-bounds", goalAttackProbe "global-atomic-cell-zero-raw-box:goal:prune-abort-aux-take-once-and-branch-corner", goalAttackProbe "global-atomic-cell-zero-raw-box:goal:zero-double-aux-claim-or-counter-regression"]

def_live_receipt actorDirectForwardDispatch "actor-direct-forward-dispatch"
  sources: ["runtime/concurrency/features/actor-dispatch-pool/pool.ss" @@ "c373cf6c8dec185b4140d8775bddfa21"]
  spec:    ("dev/proofs/quint/actor_direct_forward_dispatch_spec.qnt" @@ "c615126f4e394de83a043887adc6c306")
  oracle:  ("t/conformance/actor-direct-forward-dispatch-itf-conformance.ss" @@ "7190f511526d696360ffe44026bb9de7")
  digest:  "c70a11ea523e427f8cad8d7e1857e92f"
  probes:  [conformanceProbe "actor-direct-forward-dispatch:itf-conformance", faultKillProbe "actor-direct-forward-dispatch:non-vacuity-fault-kill", boundaryKillProbe "actor-direct-forward-dispatch:adaptive-sizing-drain-before-stop-and-seqno-cas", concurrencyKillProbe "actor-direct-forward-dispatch:concurrent-admit-vs-drain-close-and-dup-cas-storm", goalAttackProbe "actor-direct-forward-dispatch:goal:close-under-flight-corner", goalAttackProbe "actor-direct-forward-dispatch:goal:zero-thread-conservation-safety"]

def_live_receipt adaptiveSupervisedActor "adaptive-supervised-actor"
  sources: ["runtime/concurrency/features/adaptive-actor-plan/plan.ss" @@ "83c500ca293bb98d24d9d83420703577", "runtime/concurrency/features/adaptive-actor-supervisor/actor-types.ss" @@ "5fdb67c6e1ea151a8890bc748d7eb46a", "runtime/concurrency/features/adaptive-actor-supervisor/supervisor.ss" @@ "1de04778d7fceffa77c977c85c8e2102", "runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime.ss" @@ "5e6c9c2273138ee120ce4388965ca74f"]
  spec:    ("dev/proofs/quint/adaptive_supervised_actor_spec.qnt" @@ "264f32d6bb43714c22dc2d94ca56f381")
  oracle:  ("t/conformance/adaptive-supervised-actor-itf-conformance.ss" @@ "dd4057c8ed376bb6fb0ba884c7f8379c")
  digest:  "03c2315adc462e4844e71afa1f032e43"
  probes:  [conformanceProbe "adaptive-supervised-actor:itf-conformance", faultKillProbe "adaptive-supervised-actor:non-vacuity-fault-kill", concurrencyKillProbe "adaptive-supervised-actor:concurrent-cas-rescale-monotonic-gen-and-credit-conservation", boundaryKillProbe "adaptive-supervised-actor:sizing-antitonicity-restart-escalation-and-burst-actor"]

def_live_receipt concurrencyPoolActorTeardown "concurrency-pool-actor-teardown"
  sources: ["runtime/concurrency/features/actor-worker-pool/pool.ss" @@ "b0d80b6c263443b17fe14fc95bf57019", "runtime/concurrency/features/actor-worker-pool/draft-staging.ss" @@ "eda150d4af36c88671c603a9b253c818"]
  spec:    ("dev/proofs/quint/concurrency_pool_actor_teardown_and_atomic_state_negative_mutants.qnt" @@ "b45766215223938292024e480cb2dd49")
  oracle:  ("t/yanxu/Runtime/concurrency/actor-worker-pool-single-authority-convergence-pbt-test.ss" @@ "64d60ecd3d07c01006a5901dafdf494c")
  digest:  "35336452197ab78c00b0d116ddf68c18"
  probes:  [conformanceProbe "concurrency-pool-actor-teardown:itf-conformance", faultKillProbe "concurrency-pool-actor-teardown:non-vacuity-fault-kill", goalAttackProbe "concurrency-pool-actor-teardown:goal:closed-handle-and-fiber-rollback-corner", goalAttackProbe "concurrency-pool-actor-teardown:goal:teardown-atomic-state-safety", conformanceProbe "concurrency-pool-actor-teardown:quint-loader-check"]

def_live_receipt directReplyQuorumAndFence "direct-reply-quorum-and-fence"
  sources: ["runtime/concurrency/race-coordinator.ss" @@ "2971e466a353368dbeec50913d2351ac"]
  spec:    ("dev/proofs/quint/actor-race-quorum-stream/direct_reply_quorum_and_fence_spec.qnt" @@ "a857965c9ecbedc98b4072412a3923b9")
  oracle:  ("t/conformance/direct-reply-quorum-and-fence-itf-conformance.ss" @@ "980c82aee7e22543494c8571e10d49f0")
  digest:  "c14a8a8a2f87787df4f59b7d17a5f14c"
  probes:  [conformanceProbe "direct-reply-quorum-and-fence:itf-conformance", faultKillProbe "direct-reply-quorum-and-fence:non-vacuity-fault-kill", concurrencyKillProbe "direct-reply-quorum-and-fence:concurrent-race-calm-and-fence-stress", boundaryKillProbe "direct-reply-quorum-and-fence:oob-overflow-and-monotone-quorum"]

def_live_receipt fiberContinuationActorExecutor "fiber-continuation-actor-executor"
  sources: ["runtime/concurrency/features/fiber-continuation-lane/lane.ss" @@ "342d91bd07b30cbee24458b6b4e7d76c", "runtime/concurrency/features/actor-executor/executor.ss" @@ "d62ea725f27db4c765a47d945513ba43"]
  spec:    ("dev/proofs/quint/fiber-actor-spec-slice/fiber_actor_spec_slice.qnt" @@ "271af47cfacce47a9f914321e92d5196")
  oracle:  ("t/yanxu/Runtime/concurrency/runtime-actor-executor-worker-chain-features-pbt-test.ss" @@ "0c124842e8ce9be579250bd7ba5f6307")
  digest:  "cda988a91f3ffba40f4bf86d064497b4"
  probes:  [conformanceProbe "fiber-continuation-actor-executor:itf-conformance", faultKillProbe "fiber-continuation-actor-executor:non-vacuity-fault-kill", goalAttackProbe "fiber-continuation-actor-executor:goal:fiber-actor-isolation-safety", goalAttackProbe "fiber-continuation-actor-executor:goal:hot-fiber-preemption-corner", conformanceProbe "fiber-continuation-actor-executor:quint-loader-check"]

def_live_receipt lockfreeTopicAndAffinityDirectory "lockfree-topic-and-affinity-directory"
  sources: ["runtime/concurrency/topic-directory.ss" @@ "79a8dd23446c500fecdd9eedf0529d24"]
  spec:    ("dev/proofs/quint/lockfree_engine_index_and_topic_directory_spec.qnt" @@ "42b462886d7ed8f188b9d28323e3b2a9")
  oracle:  ("t/conformance/topic-directory-itf-conformance.ss" @@ "a3b03844889dcc9ddee3b7943e79f643")
  digest:  "ad7709d97c44ceb127ddfb5276371b65"
  probes:  [conformanceProbe "lockfree-topic-and-affinity-directory:itf-conformance", faultKillProbe "lockfree-topic-and-affinity-directory:non-vacuity-fault-kill", concurrencyKillProbe "topic-directory:concurrent-affinity-put-evict-epoch-fence", boundaryKillProbe "topic-directory:opaque-node-fanout-and-expert-bitmap-affinity"]

def_live_receipt microStreamBroker "micro-stream-broker"
  sources: ["runtime/concurrency/micro-stream.ss" @@ "6159e720bafc0838200a0bb33468aa2a"]
  spec:    ("dev/proofs/quint/actor-race-quorum-stream/micro_stream_broker_spec.qnt" @@ "f95e5a534868f51a3552ea00a846e721")
  oracle:  ("t/conformance/micro-stream-broker-itf-conformance.ss" @@ "bfaa355b3b352b1c4685c8c8afe20eda")
  digest:  "6ce9bb8c2fa2793348d4709f61bdf67d"
  probes:  [conformanceProbe "micro-stream-broker:itf-conformance", faultKillProbe "micro-stream-broker:non-vacuity-fault-kill", concurrencyKillProbe "micro-stream-broker:concurrent-dekker-wake-piggyback-and-nonneg-pending", boundaryKillProbe "micro-stream-broker:fair-alternation-and-atomic-receipt-fail-closed"]

def_live_receipt bankedGdnPoolAndSafeQuotient "banked-gdn-pool-and-safe-quotient"
  sources: ["runtime/decode/banked-gdn-pool.ss" @@ "327cfda5efc475ad86b940aab50c48aa", "runtime/decode/canonical-quotient-verifier.ss" @@ "d3a0fffc61b021a88b73f36529106636"]
  spec:    ("dev/proofs/quint/shannon-entropy-bpat/banked_gdn_pool_and_safe_quotient_spec.qnt" @@ "e1ddc74716798dbba1ec4d40170fc038")
  oracle:  ("t/conformance/banked-gdn-quotient-itf-conformance.ss" @@ "79ab09754c17ca7b6c173616a9c53682")
  digest:  "dd2543c9a8453fcb36dfb9a9a847484b"
  probes:  [conformanceProbe "banked-gdn-pool-and-safe-quotient:itf-conformance", faultKillProbe "banked-gdn-pool-and-safe-quotient:non-vacuity-fault-kill", algebraicLawRefuteProbe "banked-gdn-pool-and-safe-quotient:attack:quotient-non-idempotent-optimization", goalAttackProbe "banked-gdn-pool-and-safe-quotient:goal:quotient-idempotent-closure-law", permutationKillProbe "canonical-quotient:sibling-order-invariance"]

def_live_receipt epistemicTraceJitGossip "epistemic-trace-jit-gossip"
  sources: ["runtime/decode/epistemic-trace-jit.ss" @@ "0b7de3cfda7576722bc43d267f620d67"]
  spec:    ("dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit.qnt" @@ "df9504c32601436bd54d2ade8cc45da9")
  oracle:  ("t/conformance/epistemic-trace-jit-gossip-itf-conformance.ss" @@ "8155e131d67dd073e2901354f3821f3b")
  digest:  "f5b3ef334c518f30c5d0bfed68bc353e"
  probes:  [conformanceProbe "epistemic-trace-jit-gossip:itf-conformance", faultKillProbe "epistemic-trace-jit-gossip:non-vacuity-fault-kill", goalAttackProbe "epistemic-trace-jit-gossip:goal:super32-annihilation-corner", goalAttackProbe "epistemic-trace-jit-gossip:goal:zero-poison-or-sram-overflow", boundaryKillProbe "epistemic-trace-jit:byzantine-downgrade-shield-window-and-empty-anchor", faultKillProbe "epistemic-trace-jit:wire-tamper-cross-model-oversize-and-quotient-idempotence"]

def_live_receipt geometricWaveHorizon "geometric-wave-horizon"
  sources: ["runtime/decode/geometric-wave-horizon.ss" @@ "008479654eaff83962521c7cdb789975", "runtime/decode/epistemic-wave-governor.ss" @@ "b84384f1bb5c4cdf0456d4ab101ad13f"]
  spec:    ("dev/proofs/quint/geometric_wave_horizon_spec.qnt" @@ "07111a10d6b9c53677d395407b74809e")
  oracle:  ("t/conformance/geometric-wave-horizon-itf-conformance.ss" @@ "8194d6cb6bfd85b5b1fa39ad0156b7d4")
  digest:  "be7574856c8bffdc615fbc00f141d805"
  probes:  [conformanceProbe "geometric-wave-horizon:itf-conformance", faultKillProbe "geometric-wave-horizon:non-vacuity-fault-kill", boundaryKillProbe "geometric-wave-horizon:boundary-occupancy-and-governor-math", concurrencyKillProbe "geometric-wave-horizon:concurrent-prewarm-stats-and-shape-memo-poisoning"]

def_live_receipt prewarmEgraphAutolock "prewarm-egraph-autolock"
  sources: ["runtime/decode/prewarm-egraph-autolock.ss" @@ "7c28babc59cbccd5f3224aedbadb4594"]
  spec:    ("dev/proofs/quint/persistent-cps-mimo-trace-jit/prewarm_egraph_autolock.qnt" @@ "a77558c2099fcf31a6bc340637e90c4a")
  oracle:  ("t/conformance/prewarm-egraph-autolock-itf-conformance.ss" @@ "3acd4fe547673ed04b5ed0966fb32929")
  digest:  "6763c4118f61ac8bf303283cca5e6d2e"
  probes:  [conformanceProbe "prewarm-egraph-autolock:itf-conformance", faultKillProbe "prewarm-egraph-autolock:non-vacuity-fault-kill", optimizationRefuteProbe "prewarm-egraph-autolock:attack:egraph-rewrite-non-zero-ulp-fastpath", boundaryKillProbe "prewarm-egraph-autolock:occupancy-overflow-sram-ceiling-and-dedup", faultKillProbe "prewarm-egraph-autolock:zero-ulp-rewrite-rejection-and-hardware-envelope"]

def_live_receipt actorDataPlaneLifecycle "actor-data-plane-lifecycle"
  sources: ["runtime/emmu-kv/features/pd-slab-stage/stage.ss" @@ "2365d32c33f8ed3bcbd828267fe1d1d3", "runtime/concurrency/features/adaptive-actor-supervisor/supervisor.ss" @@ "1de04778d7fceffa77c977c85c8e2102"]
  spec:    ("dev/proofs/quint/actor_data_plane_lifecycle_spec.qnt" @@ "181e3fd2491edf48021e4b5c1a575250")
  oracle:  ("t/conformance/actor-data-plane-lifecycle-itf-conformance.ss" @@ "6e05fb6828743cf39cc8649440f016d1")
  digest:  "31e261ba3e4d230285c539017882acbc"
  probes:  [conformanceProbe "actor-data-plane-lifecycle:itf-conformance", faultKillProbe "actor-data-plane-lifecycle:non-vacuity-fault-kill", concurrencyKillProbe "pd-slab-stage:no-closed-ct-zombie-after-purge"]

def_live_receipt emmuKvBranchStealTable "emmu-kv-branch-steal-table"
  sources: ["runtime/emmu-kv/branch-steal-table.ss" @@ "de12a274148c945aec4cf64a3e8cef5a"]
  spec:    ("dev/proofs/quint/emmu_kv_branch_steal_table_lifecycle_spec.qnt" @@ "ba6cadd1a1d1fea193e97b1285ff2e59")
  oracle:  ("t/conformance/branch-steal-itf-conformance.ss" @@ "0eda71edf03ee9e2f37d008cd3336839")
  digest:  "43ccee83f3a892579486cbe8a0d0ff57"
  probes:  [conformanceProbe "emmu-kv-branch-steal-table:itf-conformance", faultKillProbe "emmu-kv-branch-steal-table:non-vacuity-fault-kill"]

def_live_receipt emmuKvTierDiskStore "emmu-kv-tier-disk-store"
  sources: ["runtime/emmu-kv/tier-disk-store.ss" @@ "18f92b3845e39a702535ce12dce4589a", "std/lease/emmu-slab-arena.ss" @@ "630545a5b21a462064a04e23e4c78425", "std/lease/emmu-slab-storage.ss" @@ "489e1c2894753786b8e173590bd4579e"]
  spec:    ("dev/proofs/quint/emmu_kv_tier_disk_store_persistence_spec.qnt" @@ "4452f96e1f457ef03413be429ec6324d")
  oracle:  ("t/conformance/tier-disk-store-itf-conformance.ss" @@ "c35620937511931ada17a4c462a30a81")
  digest:  "f26c3b723640d571d66f6d8c1b9f990d"
  probes:  [conformanceProbe "emmu-kv-tier-disk-store:itf-conformance", faultKillProbe "emmu-kv-tier-disk-store:non-vacuity-fault-kill", faultKillProbe "tier-disk-store:inplace-corrupt-self-heal"]

def_live_receipt emmuKvTierDramBank "emmu-kv-tier-dram-bank"
  sources: ["runtime/emmu-kv/tier-dram-bank.ss" @@ "fed1cc9a4f6d535563e91771132b578b", "std/lease/emmu-slab-arena.ss" @@ "630545a5b21a462064a04e23e4c78425", "std/lease/emmu-slab-storage.ss" @@ "489e1c2894753786b8e173590bd4579e"]
  spec:    ("dev/proofs/quint/emmu_kv_tier_dram_bank_offload_restore_spec.qnt" @@ "56bc516ad4d3885cacfb9bd065a5110b")
  oracle:  ("t/conformance/tier-dram-bank-itf-conformance.ss" @@ "8035c8e2ad6049c730b113944348e829")
  digest:  "a424f9808a31d575eb6dca151db9258a"
  probes:  [conformanceProbe "emmu-kv-tier-dram-bank:itf-conformance", faultKillProbe "emmu-kv-tier-dram-bank:non-vacuity-fault-kill", boundaryKillProbe "tier-dram-bank:unallocated-slab-fail-closed"]

def_live_receipt emmuSeqlockDirectoryAtomicHydrate "emmu-seqlock-directory-atomic-hydrate"
  sources: ["runtime/emmu-kv/gambit-emmu-slab.ss" @@ "0a1c4b1bdb7930bbe7e48f4216e432c7", "runtime/emmu-kv/short-circuit-mmu.ss" @@ "438de278ec343125a037ed770bab90ae"]
  spec:    ("dev/proofs/quint/emmu_seqlock_directory_atomic_hydrate_spec.qnt" @@ "6c371a905c2d856a0be2e87fa14b40dc")
  oracle:  ("t/conformance/emmu-seqlock-directory-atomic-hydrate-itf-conformance.ss" @@ "1b33ddc00b7023c0b186da5b6ed509e4")
  digest:  "975e990490059558bc3a4eec876c5ea2"
  probes:  [conformanceProbe "emmu-seqlock-directory-atomic-hydrate:itf-conformance", faultKillProbe "emmu-seqlock-directory-atomic-hydrate:non-vacuity-fault-kill", goalAttackProbe "emmu-seqlock-directory-atomic-hydrate:goal:dense-probe-backward-shift-corner", goalAttackProbe "emmu-seqlock-directory-atomic-hydrate:goal:zero-torn-read-and-double-grad", concurrencyKillProbe "emmu-seqlock-directory:concurrent-seqlock-readers-vs-install-revoke-and-hydrate", boundaryKillProbe "emmu-seqlock-directory:knuth-backward-shift-exact-once-grad-and-boot-barrier"]

def_live_receipt lazyOverclockGovernance "lazy-overclock-governance"
  sources: ["runtime/emmu-kv/lazy-overclock.ss" @@ "b6b4bff84de499a3549e7d9208061bc1"]
  spec:    ("dev/proofs/quint/lazy_overclock_governance_and_short_circuit_serving_spec.qnt" @@ "213c61c5ec40d02762f1b229bbb56f38")
  oracle:  ("t/conformance/lazy-overclock-governance-itf-conformance.ss" @@ "82e43eca50ad4cec19f8825e8d433fd0")
  digest:  "c4f5fb10648bf9a0488cd6032c0d8dc8"
  probes:  [conformanceProbe "lazy-overclock-governance:itf-conformance", faultKillProbe "lazy-overclock-governance:non-vacuity-fault-kill", concurrencyKillProbe "lazy-overclock-governance:concurrent-pin-shed-drain-and-destroy-freeze", boundaryKillProbe "lazy-overclock-governance:pinned-slab-floor-warm-export-and-overflow-guard"]

def_live_receipt meshResidencyGovernor "mesh-residency-governor"
  sources: ["runtime/residency/mesh-residency-governor.ss" @@ "e5beb782ac07fb0fa4a62e68f88aca58"]
  spec:    ("dev/proofs/quint/mesh_residency_governor_spec.qnt" @@ "8fd6196dafe6694837ac8c822594d568")
  oracle:  ("t/conformance/mesh-residency-governor-itf-conformance.ss" @@ "d186fd2c7f7057f042567744f0b070d8")
  digest:  "87b03a0d4ba83f755c2059d767cbcc5d"
  probes:  [conformanceProbe "mesh-residency-governor:itf-conformance", faultKillProbe "mesh-residency-governor:non-vacuity-fault-kill", boundaryKillProbe "mesh-residency-governor:antitone-branch-lease-open-and-clamp-bounds", backwardRefuteProbe "mesh-residency-governor:attack:buggy-open-lease-inversion", concurrencyKillProbe "mesh-residency-governor:concurrent-eager-poo-telemetry-and-reset", goalAttackProbe "mesh-residency-governor:goal:no-open-steal-or-leak", goalAttackProbe "mesh-residency-governor:goal:open-breaker-max-pressure"]

def_live_receipt clusterRouterEppLifecycle "cluster-router-epp-lifecycle"
  sources: ["server/idwr-mesh/cluster-router-epp-state.ss" @@ "1334785ce0b1a10d1620abfd3863451b", "server/idwr-mesh/cluster-router-epp-scoring.ss" @@ "37503348da9e6fbccf6ab4acb5088c91"]
  spec:    ("dev/proofs/quint/cluster_router_epp_sync_lifecycle_spec.qnt" @@ "f217d0c96ef6e2148f1d95efac6fa947")
  oracle:  ("t/conformance/cluster-router-epp-itf-conformance.ss" @@ "3317b82f3524d0ba23dc9ecdf4ae4223")
  digest:  "01cef662d9481936eef6259e8ce51937"
  probes:  [conformanceProbe "cluster-router-epp-lifecycle:itf-conformance", faultKillProbe "cluster-router-epp-lifecycle:non-vacuity-fault-kill", concurrencyKillProbe "cluster-router-epp:cas-exact-once-start-stop-race", boundaryKillProbe "cluster-router-epp:owner-fifo-reinsert-and-bounded-compaction"]

def_live_receipt clusterTrafficGovernanceSync "cluster-traffic-governance-sync"
  sources: ["server/idwr-mesh/cluster-traffic-governance-state.ss" @@ "dbaae8b58be2f0fd52d1df64974a602b"]
  spec:    ("dev/proofs/quint/cluster_traffic_governance_sync_spec.qnt" @@ "7549822f562184b5fc88c96fcf70123b")
  oracle:  ("t/conformance/cluster-traffic-governance-itf-conformance.ss" @@ "cd67e2b7b7fda78668868b1ee111ecb8")
  digest:  "e8456c679d67110dc2979d495b2e9b99"
  probes:  [conformanceProbe "cluster-traffic-governance-sync:itf-conformance", faultKillProbe "cluster-traffic-governance-sync:non-vacuity-fault-kill", goalAttackProbe "cluster-traffic-governance-sync:goal:lossless-bounded-fifo-safety", goalAttackProbe "cluster-traffic-governance-sync:goal:overflow-and-shed-corner", boundaryKillProbe "cluster-traffic-governance:canary-weight-clamp-and-lossless-reclaim", concurrencyKillProbe "cluster-traffic-governance:concurrent-proto-clamp-vs-admit-and-snapshot"]

def_live_receipt globalPooSlotAtomicCell "global-poo-slot-atomic-cell"
  sources: ["runtime/emmu-kv/mesh-serving-sync-governor.ss" @@ "5d7fadba7e2f0a7d0a9de34eaed25269"]
  spec:    ("dev/proofs/quint/global_poo_slot_atomic_cell_safety_spec.qnt" @@ "5365299c8a0c9c4775af41365d2fd95a")
  oracle:  ("t/conformance/global-poo-slot-atomic-cell-itf-conformance.ss" @@ "a417bbea1392d57d0c1f02735e13bd81")
  digest:  "932451041030ff68f5024e7aaf5edd51"
  probes:  [conformanceProbe "global-poo-slot-atomic-cell:itf-conformance", faultKillProbe "global-poo-slot-atomic-cell:non-vacuity-fault-kill", backwardRefuteProbe "global-poo-slot-atomic-cell:attack:raw-box-double-release-race", concurrencyKillProbe "global-poo-slot-atomic-cell:concurrent-fd-swap-policy-and-drain-storm", goalAttackProbe "global-poo-slot-atomic-cell:goal:drain-reject-and-dup-fd-corner", goalAttackProbe "global-poo-slot-atomic-cell:goal:zero-double-release-or-policy-regression", boundaryKillProbe "global-poo-slot-atomic-cell:governor-refcount-seq-gate-and-poo-slots"]

def_live_receipt meshGatewaySyncLifecycle "mesh-gateway-sync-lifecycle"
  sources: ["server/idwr-mesh/mesh-gateway-state.ss" @@ "17b568a00f041414baa6769b3e9f3f7b", "server/idwr-mesh/mesh-gateway-codec.ss" @@ "9a1876fe6407563c175c306f7d520df1"]
  spec:    ("dev/proofs/quint/mesh_gateway_sync_lifecycle_spec.qnt" @@ "fc5fd8333a0e3d2f1e03db0f40a59d30")
  oracle:  ("t/conformance/mesh-gateway-sync-lifecycle-itf-conformance.ss" @@ "c9f4237bdc62e2d3803ff2dea66b92a7")
  digest:  "b0766cde4edb2c6d1154ce47aab69053"
  probes:  [conformanceProbe "mesh-gateway-sync-lifecycle:itf-conformance", faultKillProbe "mesh-gateway-sync-lifecycle:non-vacuity-fault-kill", boundaryKillProbe "mesh-gateway-sync-lifecycle:codec-validation-dynamic-config-sync-and-unwind", concurrencyKillProbe "mesh-gateway-sync-lifecycle:concurrent-cas-lifecycle-conns-and-stats-storm"]

def_live_receipt stateHandoffSyncAndSeal "state-handoff-sync-and-seal"
  sources: ["server/idwr-mesh/state-handoff-state.ss" @@ "b3c7f59ece5b6f28cc6c63bad2e4fd1c", "server/idwr-mesh/state-handoff-routes.ss" @@ "a545dddfd681b117ce4d7972c47d7fbc", "server/idwr-mesh/state-handoff-codec.ss" @@ "0e930b073f789fc2f5debec7cb247601"]
  spec:    ("dev/proofs/quint/state_handoff_sync_seal_spec.qnt" @@ "0b977af0628593c877c5f2d323f966e4")
  oracle:  ("t/conformance/state-handoff-sync-seal-itf-conformance.ss" @@ "498b490e3f06a7baa100b0fd470a4231")
  digest:  "d5808b2aaa85aa5a68a3880a2edea732"
  probes:  [conformanceProbe "state-handoff-sync-and-seal:itf-conformance", faultKillProbe "state-handoff-sync-and-seal:non-vacuity-fault-kill", goalAttackProbe "state-handoff-sync-and-seal:goal:tamper-or-tenant-conflict-corner", goalAttackProbe "state-handoff-sync-and-seal:goal:zero-cross-tenant-or-unsafe-accept", concurrencyKillProbe "state-handoff:concurrent-import-evict-and-telemetry-stress", boundaryKillProbe "state-handoff:negative-tenant-aba-fifo-and-cap-shrink"]

def_live_receipt ascentMonotonicLongHorizonFixpoint "ascent-monotonic-long-horizon-fixpoint"
  sources: ["std/algorithms/long-horizon-lineage-ascent-evolution.ss" @@ "d0d7bbc75421985ccf0e98fecc121345"]
  spec:    ("dev/proofs/quint/ascent_monotonic_long_horizon_fixpoint_spec.qnt" @@ "02dd091e92efe388ab83006053e127a3")
  oracle:  ("t/yanxu/Std/std-long-horizon-lineage-ascent-evolution-pbt-test.ss" @@ "43f6657cdca239f527e123879d505301")
  digest:  "e04d95ef0f3f219845a4bf85083c5e1f"
  probes:  [conformanceProbe "ascent-monotonic-long-horizon-fixpoint:itf-conformance", faultKillProbe "ascent-monotonic-long-horizon-fixpoint:non-vacuity-fault-kill", optimizationRefuteProbe "ascent-monotonic-long-horizon-fixpoint:attack:ascent-stale-epoch-and-stratum-regression", goalAttackProbe "ascent-monotonic-long-horizon-fixpoint:goal:ascent-monotonic-master-invariants", conformanceProbe "ascent-monotonic-long-horizon-fixpoint:quint-loader-check"]

def_live_receipt breakerBirthAndSseFraming "breaker-birth-and-sse-framing"
  sources: ["std/algorithms/breaker-birth-and-sse-framing-policy.ss" @@ "74b59aac70b0610a83b4ddf37b644911"]
  spec:    ("dev/proofs/quint/breaker_birth_and_sse_framing_spec.qnt" @@ "f882d18d2b6ead568445bb9e4b00280c")
  oracle:  ("t/conformance/breaker-birth-and-sse-framing-itf-conformance.ss" @@ "0a215044b8b4c55fd924bf3b8f81cdaf")
  digest:  "1999b04cc3b6c9406bd65f5226314396"
  probes:  [conformanceProbe "breaker-birth-and-sse-framing:itf-conformance", faultKillProbe "breaker-birth-and-sse-framing:non-vacuity-fault-kill", backwardReachProbe "breaker-birth-and-sse-framing:attack:defensive-healthy-cold-boot-sse-stream", backwardRefuteProbe "breaker-birth-and-sse-framing:attack:genuine-low-ram-or-swap-at-birth", backwardRefuteProbe "breaker-birth-and-sse-framing:attack:open-breaker-stale-wedge", backwardRefuteProbe "breaker-birth-and-sse-framing:attack:prebirth-burn-false-trip", backwardRefuteProbe "breaker-birth-and-sse-framing:attack:premature-200-on-prefill-error", boundaryKillProbe "breaker-birth-and-sse-framing:birth-burn-crisis-sse-framing-and-aot-bounds", concurrencyKillProbe "breaker-birth-and-sse-framing:concurrent-policy-invariance", goalAttackProbe "breaker-birth-and-sse-framing:goal:reach-healthy-birth-crisis-reject-and-rt118-trip", goalAttackProbe "breaker-birth-and-sse-framing:goal:reach-open-refresh-sse-500-and-stale-aot", goalAttackProbe "breaker-birth-and-sse-framing:goal:refute-breaker-birth-and-sse-safety"]

def_live_receipt byteDfaBpeJumpRefinement "byte-dfa-bpe-jump-refinement"
  sources: ["std/algorithms/byte-dfa.ss" @@ "4868fec83ee88862c7bbab823ae4e79c"]
  spec:    ("dev/proofs/quint/transactional-plan-rollback/continuation_bytedfa_cow_repair.qnt" @@ "25e141bba3bb75ef14b181ea8d83158e")
  oracle:  ("t/yanxu/Std/algorithms/byte-dfa-pure-pbt-test.ss" @@ "1b426f3aedf9bb85b945ab47bbba9796")
  digest:  "22f3edab1e07c39b8db7d70b37a98a33"
  probes:  [conformanceProbe "byte-dfa-bpe-jump-refinement:itf-conformance", faultKillProbe "byte-dfa-bpe-jump-refinement:non-vacuity-fault-kill", optimizationRefuteProbe "byte-dfa-bpe-jump-refinement:attack:byte-dfa-naive-out-degree-one-bpe-split-counterexample", goalAttackProbe "byte-dfa-bpe-jump-refinement:goal:byte-dfa-continuation-repair-and-release-corner", goalAttackProbe "byte-dfa-bpe-jump-refinement:goal:byte-dfa-continuation-repair-master-safety", conformanceProbe "byte-dfa-bpe-jump-refinement:quint-loader-check"]

def_live_receipt byzantineEpistemicMesh "byzantine-epistemic-mesh"
  sources: ["std/algorithms/byzantine-epistemic-mesh.ss" @@ "2685198ec9d7d643109896617b9cd4f3"]
  spec:    ("dev/proofs/quint/byzantine_proof_carrying_epistemic_mesh_spec.qnt" @@ "42b44d1a8cf5f54d412313bef0215ee0")
  oracle:  ("t/conformance/byzantine-epistemic-mesh-itf-conformance.ss" @@ "d9f8c7913942cbef39db7ff97f7163ea")
  digest:  "291d0013f9f6c4d9e1158a214f6edab1"
  probes:  [conformanceProbe "byzantine-epistemic-mesh:itf-conformance", faultKillProbe "byzantine-epistemic-mesh:non-vacuity-fault-kill", concurrencyKillProbe "byzantine-mesh:concurrent-revoke-vs-crdt-join-epoch-fence", boundaryKillProbe "byzantine-mesh:epoch-ceiling-saturation-and-pow2-guard"]

def_live_receipt cartridgeRevocationCoherency "cartridge-revocation-coherency"
  sources: ["std/algorithms/proof-carrying-skill-cartridge.ss" @@ "d274beb79af7f1e52baf8cb84d7dece7", "std/algorithms/epistemic-decision-collapse.ss" @@ "860fa51a994af3319564018ea63f7171"]
  spec:    ("dev/proofs/quint/cartridge_revocation_coherency_spec.qnt" @@ "8d284d07cac86130954beb52b82a8561")
  oracle:  ("t/conformance/cartridge-revocation-coherency-itf-conformance.ss" @@ "dbc44dcdf35e4029de465ce6659e78b0")
  digest:  "8b74cc4ac160f98130a4b78e7777dff7"
  probes:  [conformanceProbe "cartridge-revocation-coherency:itf-conformance", faultKillProbe "cartridge-revocation-coherency:non-vacuity-fault-kill", concurrencyKillProbe "cartridge-revocation-coherency:concurrent-revoke-vs-seed-and-lookup", goalAttackProbe "cartridge-revocation-coherency:goal:foreign-revocation-corner", goalAttackProbe "cartridge-revocation-coherency:goal:zero-stale-serve-and-launder", boundaryKillProbe "cartridge-revocation-coherency:negative-ns-reject-and-pow2-guard"]

def_live_receipt chatTurnPrefixAndWorkerLifecycle "chat-turn-prefix-and-worker-lifecycle"
  sources: ["std/algorithms/chat-turn-lifecycle-policy.ss" @@ "4c49d6e0d382cef8be26d5a0e5b37776"]
  spec:    ("dev/proofs/quint/chat_turn_prefix_and_worker_lifecycle_spec.qnt" @@ "5e71db6f602fa9875c59abc6fe60e2c9")
  oracle:  ("t/conformance/chat-turn-prefix-and-worker-lifecycle-itf-conformance.ss" @@ "2d6a7439e75242e3e8d64b75d04f67f5")
  digest:  "c8f6901ccaf537769bb4723c24444aec"
  probes:  [conformanceProbe "chat-turn-prefix-and-worker-lifecycle:itf-conformance", faultKillProbe "chat-turn-prefix-and-worker-lifecycle:non-vacuity-fault-kill", concurrencyKillProbe "chat-turn-prefix-and-worker-lifecycle:concurrent-parent-pipe-eof-zero-orphan-completion", goalAttackProbe "chat-turn-prefix-and-worker-lifecycle:goal:reach-long-turn-live-hit", goalAttackProbe "chat-turn-prefix-and-worker-lifecycle:goal:reach-zero-orphan-and-help", goalAttackProbe "chat-turn-prefix-and-worker-lifecycle:goal:refute-lifecycle-invariants", boundaryKillProbe "chat-turn-prefix-and-worker-lifecycle:longest-prefix-cli-bounds-and-prefetch-floor"]

def_live_receipt coherentServingLeaseGovernor "coherent-serving-lease-governor"
  sources: ["std/algorithms/coherent-serving-lease-governor.ss" @@ "71dc3d890fe40a7d81f2d12913e483a0"]
  spec:    ("dev/proofs/quint/std_algorithms_governor_slab_pipeline_spec.qnt" @@ "234493a3a9ef539841609e509de225e8")
  oracle:  ("t/yanxu/Std/algorithms/coherent-serving-lease-governor-pure-pbt-test.ss" @@ "ed0f6e6e107a1b7bf14a2186a6ed6635")
  digest:  "9fb32717b30c5ad5b1e1a5132a5861a4"
  probes:  [conformanceProbe "coherent-serving-lease-governor:itf-conformance", faultKillProbe "coherent-serving-lease-governor:non-vacuity-fault-kill", optimizationRefuteProbe "coherent-serving-lease-governor:attack:coherent-lease-naive-unaligned-and-stale-commit-counterexample", goalAttackProbe "coherent-serving-lease-governor:goal:coherent-lease-governor-master-safety", goalAttackProbe "coherent-serving-lease-governor:goal:coherent-lease-semantic-bump-and-bundle-corner", conformanceProbe "coherent-serving-lease-governor:quint-loader-check"]

def_live_receipt coldBootAndMmapPrefill "cold-boot-and-mmap-prefill"
  sources: ["std/algorithms/cold-boot-and-mmap-prefill-policy.ss" @@ "38fe631c0988967f9f692d1f0b0d8c80"]
  spec:    ("dev/proofs/quint/cold_boot_and_mmap_prefill_spec.qnt" @@ "8b792960e394dc8107e58266aaf6d883")
  oracle:  ("t/conformance/cold-boot-and-mmap-prefill-itf-conformance.ss" @@ "4dcca793d2b49e8901942efb42f89581")
  digest:  "63774f8f372a308a7a5bf37ffd476f8f"
  probes:  [conformanceProbe "cold-boot-and-mmap-prefill:itf-conformance", faultKillProbe "cold-boot-and-mmap-prefill:non-vacuity-fault-kill", backwardRefuteProbe "cold-boot-and-mmap-prefill:attack:corrupt-artifact-cache", backwardReachProbe "cold-boot-and-mmap-prefill:attack:defensive-cold-boot-recovery", backwardRefuteProbe "cold-boot-and-mmap-prefill:attack:eager-base-msl-compile", backwardRefuteProbe "cold-boot-and-mmap-prefill:attack:monolithic-no-readahead-storm", backwardRefuteProbe "cold-boot-and-mmap-prefill:attack:turn1-sync-pack-and-bg-contention", boundaryKillProbe "cold-boot-and-mmap-prefill:chunk-lazy-cache-and-turn1-pack-bounds", concurrencyKillProbe "cold-boot-and-mmap-prefill:concurrent-active-turn-preempts-prefetch", goalAttackProbe "cold-boot-and-mmap-prefill:goal:reach-safe-large-mmap-and-cache-lifecycle", goalAttackProbe "cold-boot-and-mmap-prefill:goal:reach-warm-pack-and-active-turn-yield", goalAttackProbe "cold-boot-and-mmap-prefill:goal:refute-cold-boot-and-mmap-safety"]

def_live_receipt counterfactualCausalRefutation "counterfactual-causal-refutation"
  sources: ["std/algorithms/counterfactual-causal-refutation.ss" @@ "e0d5a1cc5aae2cf904659ee3e4585519"]
  spec:    ("dev/proofs/quint/counterfactual_causal_refutation_spec.qnt" @@ "7fb50402e895a40409357f1b4aaaa248")
  oracle:  ("t/conformance/counterfactual-causal-refutation-itf-conformance.ss" @@ "88b6b14fe84e5541cbe8b6904d4ca668")
  digest:  "fcddad99bcf53623aa11bd9686d74ead"
  probes:  [conformanceProbe "counterfactual-causal-refutation:itf-conformance", faultKillProbe "counterfactual-causal-refutation:non-vacuity-fault-kill", concurrencyKillProbe "counterfactual-causal-refutation:concurrent-seqlock-safe-and-gate-stress", boundaryKillProbe "counterfactual-causal-refutation:cost-dominance-clamp-and-censorship-defense"]

def_live_receipt crossRepoProofCarryingCartridge "cross-repo-proof-carrying-cartridge"
  sources: ["std/algorithms/proof-carrying-skill-cartridge.ss" @@ "d274beb79af7f1e52baf8cb84d7dece7"]
  spec:    ("dev/proofs/quint/cross_repo_proof_carrying_cartridge_spec.qnt" @@ "39936c649cdbbf31c2f82175ac860e0c")
  oracle:  ("t/yanxu/Std/std-wave-seventeen-proof-carrying-cartridge-test.ss" @@ "53b5b857e869759cc004e98ac5c7e5a3")
  digest:  "1050ffb19d08298eaca15d109c7378ba"
  probes:  [conformanceProbe "cross-repo-proof-carrying-cartridge:itf-conformance", faultKillProbe "cross-repo-proof-carrying-cartridge:non-vacuity-fault-kill", algebraicLawRefuteProbe "cross-repo-proof-carrying-cartridge:attack:cartridge-skip-probation-fastpath", goalAttackProbe "cross-repo-proof-carrying-cartridge:goal:cross-repo-cartridge-master-invariants", conformanceProbe "cross-repo-proof-carrying-cartridge:quint-loader-check"]

def_live_receipt dispatchResidencyGovernor "dispatch-residency-governor"
  sources: ["std/lease/dispatch-residency-governor.ss" @@ "07a7032e67f1c5097a139c5143a7eac3"]
  spec:    ("dev/proofs/quint/dispatch_residency_governor_spec.qnt" @@ "aca9c648a0716701c5a11b080e3857ff")
  oracle:  ("t/conformance/dispatch-residency-governor-itf-conformance.ss" @@ "451b95dc1a627007f96cdc59632a711b")
  digest:  "c2435d9ab32287d7d80083856ca19c11"
  probes:  [conformanceProbe "dispatch-residency-governor:itf-conformance", faultKillProbe "dispatch-residency-governor:non-vacuity-fault-kill", backwardRefuteProbe "dispatch-residency-governor:attack:buggy-open-replay", concurrencyKillProbe "dispatch-residency-governor:concurrent-eager-poo-telemetry-and-policy-derive", goalAttackProbe "dispatch-residency-governor:goal:open-breaker-tape-cap-clamp", goalAttackProbe "dispatch-residency-governor:goal:zero-hydrate-orphan-or-leak", boundaryKillProbe "dispatch-residency-governor:mode-lattice-antitone-caps-and-ttl-clamp"]

def_live_receipt emmuKvFabricSession "emmu-kv-fabric-session"
  sources: ["std/lease/profile-bundle.ss" @@ "c6071c0e9b35206536a38f1eb92629bc", "runtime/emmu-kv/still-arena-ops.ss" @@ "91ba0a11864bab6e9f99271c326ec745", "runtime/emmu-kv/container-lineage-ops.ss" @@ "bb8e3e01d7255fe12505138156af640f", "runtime/emmu-kv/spec-memo-index.ss" @@ "f82197c1f5aeb86a4281ed8cf93eb657", "runtime/emmu-kv/epoch-continuation-ring.ss" @@ "e088dc134b23b1706266b083ce655948"]
  spec:    ("dev/proofs/quint/emmu_kv_fabric_session_spec.qnt" @@ "0aa7235f162710bcc8bd7e7d4246dba4")
  oracle:  ("t/conformance/fabric-session-itf-conformance.ss" @@ "8b90136797e7b55d1b4353e168759831")
  digest:  "a767c1576c154cb3b9b415247d0c50d6"
  probes:  [conformanceProbe "emmu-kv-fabric-session:itf-conformance", faultKillProbe "emmu-kv-fabric-session:non-vacuity-fault-kill", concurrencyKillProbe "fabric-session:atomic-close-fence-barrier"]

def_live_receipt emmuStratifiedQuantCow "emmu-stratified-quant-cow"
  sources: ["std/algorithms/stratified-quant.ss" @@ "fe1645e504529e556d4eac3b974694cf"]
  spec:    ("dev/proofs/quint/epistemic-mmu-stratified-cow/epistemic_mmu_stratified_cow.qnt" @@ "55593d161f14ac983974575b68314cd4")
  oracle:  ("t/yanxu/Std/algorithms/stratified-quant-pure-pbt-test.ss" @@ "e8f49f535ffb0e02b6de63b88ca4422a")
  digest:  "e4836c0636e3add6b4bd8bf8657515bf"
  probes:  [conformanceProbe "emmu-stratified-quant-cow:itf-conformance", faultKillProbe "emmu-stratified-quant-cow:non-vacuity-fault-kill", optimizationRefuteProbe "emmu-stratified-quant-cow:attack:stratified-quant-naive-uniform-fp16-and-undirected-round-counterexample", goalAttackProbe "emmu-stratified-quant-cow:goal:emmu-stratified-cow-and-recall-corner", goalAttackProbe "emmu-stratified-quant-cow:goal:emmu-stratified-cow-master-safety", conformanceProbe "emmu-stratified-quant-cow:quint-loader-check"]

def_live_receipt emmuStreamingFabricCodec "emmu-streaming-fabric-codec"
  sources: ["std/algorithms/epistemic-fabric-codec.ss" @@ "968bd95cff1cc3a91f755db048ad454e"]
  spec:    ("dev/proofs/quint/emmu_federated_fabric_spec.qnt" @@ "6b67bbad8be5a72344bc2da3c3bd6fa3")
  oracle:  ("t/yanxu/Std/algorithms/epistemic-fabric-codec-pure-pbt-test.ss" @@ "cdbc4e67a02f3fca1dccdaf5be449a00")
  digest:  "d3089133577edb43d8c517dc21694985"
  probes:  [conformanceProbe "emmu-streaming-fabric-codec:itf-conformance", faultKillProbe "emmu-streaming-fabric-codec:non-vacuity-fault-kill", algebraicLawRefuteProbe "emmu-streaming-fabric-codec:attack:fabric-codec-cyclic-parent-and-tampered-mac-counterexample", goalAttackProbe "emmu-streaming-fabric-codec:goal:emmu-federated-fabric-master-safety", goalAttackProbe "emmu-streaming-fabric-codec:goal:emmu-federated-fabric-park-and-cow-corner", conformanceProbe "emmu-streaming-fabric-codec:quint-loader-check"]

def_live_receipt entropyFeedbackTelemetry "entropy-feedback-telemetry"
  sources: ["std/algorithms/entropy-feedback-telemetry-policy.ss" @@ "eaf1651791aad40393989a5e4de1bbfc"]
  spec:    ("dev/proofs/quint/entropy_feedback_telemetry_spec.qnt" @@ "146d22eef91ecf1cde9a3afde0c29cfb")
  oracle:  ("t/conformance/entropy-feedback-telemetry-itf-conformance.ss" @@ "687d6255d3ef0910057b66e8616d717c")
  digest:  "8b4a7e1f00646a9c39df934e389434cf"
  probes:  [conformanceProbe "entropy-feedback-telemetry:itf-conformance", faultKillProbe "entropy-feedback-telemetry:non-vacuity-fault-kill", backwardRefuteProbe "entropy-feedback-telemetry:attack:high-surprisal-unthrottled-widening", backwardRefuteProbe "entropy-feedback-telemetry:attack:nan-or-negative-entropy-bypass", backwardRefuteProbe "entropy-feedback-telemetry:attack:oversized-or-overflow-telemetry", backwardReachProbe "entropy-feedback-telemetry:attack:safe-entropy-feedback-and-telemetry", backwardRefuteProbe "entropy-feedback-telemetry:attack:stale-nonce-replay", goalAttackProbe "entropy-feedback-telemetry:goal:entropy-feedback-telemetry-master-invariants", goalAttackProbe "entropy-feedback-telemetry:goal:reach-calm-boost-surprisal-contract-and-wired-telemetry"]

def_live_receipt epistemicDecisionCollapse "epistemic-decision-collapse"
  sources: ["std/algorithms/epistemic-decision-collapse.ss" @@ "860fa51a994af3319564018ea63f7171"]
  spec:    ("dev/proofs/quint/epistemic_decision_collapse_spec.qnt" @@ "f3a0a469f09962408ff21820057fe879")
  oracle:  ("t/conformance/epistemic-decision-collapse-itf-conformance.ss" @@ "137d72fb25b746a0a4a5d5a4fe089abf")
  digest:  "53ab1195796b96f9b10de06e867c1bb4"
  probes:  [conformanceProbe "epistemic-decision-collapse:itf-conformance", faultKillProbe "epistemic-decision-collapse:non-vacuity-fault-kill", concurrencyKillProbe "epistemic-decision-collapse:concurrent-commit-fact-change-vs-lookup-fast", boundaryKillProbe "epistemic-decision-collapse:pow2-guard-negative-winner-and-bit-epoch"]

def_live_receipt epistemicFabricGovernor "epistemic-fabric-governor"
  sources: ["std/algorithms/epistemic-fabric-governor.ss" @@ "ba5b0c4518d9862dfc277f7bdf91fa93"]
  spec:    ("dev/proofs/quint/epistemic_fabric_governor_spec.qnt" @@ "17d8e560fdb7b2cf42701df79ee93979")
  oracle:  ("t/yanxu/Std/algorithms/epistemic-fabric-governor-pure-pbt-test.ss" @@ "a19c5a7599852c2ddcc5c28e902e7feb")
  digest:  "6cb103a1217641cdc7f620310c766b08"
  probes:  [conformanceProbe "epistemic-fabric-governor:itf-conformance", faultKillProbe "epistemic-fabric-governor:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "epistemic-fabric-governor:attack:fabric-naive-sink-tail-evict-counterexample", goalAttackProbe "epistemic-fabric-governor:goal:epistemic-fabric-governor-master-safety", goalAttackProbe "epistemic-fabric-governor:goal:fabric-graft-replay-and-sink-tail-corner", conformanceProbe "epistemic-fabric-governor:quint-loader-check"]

def_live_receipt epistemicGainCalibrationGovernor "epistemic-gain-calibration-governor"
  sources: ["std/algorithms/epistemic-governor.ss" @@ "d007ee62348be5c175b39875696b27fa"]
  spec:    ("dev/proofs/quint/epistemic_regime_calibration_and_bandit_spec.qnt" @@ "906c0a2eec0a44da8c0982cf0606d5d9")
  oracle:  ("t/yanxu/Std/algorithms/epistemic-governor-pure-pbt-test.ss" @@ "25c389be8881a6b35544b8c15fc1fc5f")
  digest:  "4dd6305b1447812d3f81092ab0716b3c"
  probes:  [conformanceProbe "epistemic-gain-calibration-governor:itf-conformance", faultKillProbe "epistemic-gain-calibration-governor:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "epistemic-gain-calibration-governor:attack:epistemic-governor-negative-roi-and-double-tax-counterexample", goalAttackProbe "epistemic-gain-calibration-governor:goal:epistemic-regime-calibration-master-safety", goalAttackProbe "epistemic-gain-calibration-governor:goal:epistemic-regime-hot-jit-and-disjoint-edit-corner", conformanceProbe "epistemic-gain-calibration-governor:quint-loader-check"]

def_live_receipt epistemicSiliconSynthesis "epistemic-silicon-synthesis"
  sources: ["std/algorithms/epistemic-silicon-synthesis.ss" @@ "db84b6d91a842cd1542f6dec602ac27b"]
  spec:    ("dev/proofs/quint/epistemic_to_silicon_joint_synthesis_spec.qnt" @@ "0828180b718f7ab26033969fd7bf2a7a")
  oracle:  ("t/yanxu/Std/std-wave-twentyfour-epistemic-silicon-synthesis-test.ss" @@ "2b03c693aebe65806cd174631be5e3ee")
  digest:  "98ebc2a0bae9e5e1a0e964f65368e566"
  probes:  [conformanceProbe "epistemic-silicon-synthesis:itf-conformance", faultKillProbe "epistemic-silicon-synthesis:non-vacuity-fault-kill", goalAttackProbe "epistemic-silicon-synthesis:goal:unsafe-kernel-rejection-corner", goalAttackProbe "epistemic-silicon-synthesis:goal:zero-memory-or-semantic-hazard", conformanceProbe "epistemic-silicon-synthesis:quint-loader-check"]

def_live_receipt epistemicStateAlgebra "epistemic-state-algebra"
  sources: ["std/algorithms/epistemic-state-algebra.ss" @@ "c5ccc89ca15533a9d9ad71aae383916a"]
  spec:    ("dev/proofs/quint/epistemic_state_algebra_spec.qnt" @@ "ce7d636a36c596c7754bf8abae182c39")
  oracle:  ("t/yanxu/Std/algorithms/epistemic-state-algebra-pure-pbt-test.ss" @@ "87f528faaa27eea8d97b574e0e76ea4f")
  digest:  "144fe47f0f8daa43dd913b3b81e80d1e"
  probes:  [conformanceProbe "epistemic-state-algebra:itf-conformance", faultKillProbe "epistemic-state-algebra:non-vacuity-fault-kill", algebraicLawRefuteProbe "epistemic-state-algebra:attack:epistemic-affine-commutativity-counterexample", goalAttackProbe "epistemic-state-algebra:goal:epistemic-state-algebra-repair-and-bridge-corner", goalAttackProbe "epistemic-state-algebra:goal:epistemic-state-algebra-safety", conformanceProbe "epistemic-state-algebra:quint-loader-check"]

def_live_receipt eventLatchAndDispatch "event-latch-and-dispatch"
  sources: ["std/ops/event-latch-ops.ss" @@ "e7c3cfd4a92e4e4c30c2005359907b18"]
  spec:    ("dev/proofs/quint/event_latch_and_dispatch_spec.qnt" @@ "9c6e586e4e7776d0b18502598fbceac0")
  oracle:  ("t/yanxu/Std/ops/event-latch-ops-pure-pbt-test.ss" @@ "c2f4cafef4efda3c0fc28add962e860b")
  digest:  "e22a498aaaaa1edc3efe22c07d82eba2"
  probes:  [conformanceProbe "event-latch-and-dispatch:itf-conformance", faultKillProbe "event-latch-and-dispatch:non-vacuity-fault-kill", algebraicLawRefuteProbe "event-latch-and-dispatch:attack:event-latch-lost-wakeup-and-close-counterexample", goalAttackProbe "event-latch-and-dispatch:goal:event-latch-and-dispatch-master-safety", goalAttackProbe "event-latch-and-dispatch:goal:event-latch-epoch-and-close-corner", conformanceProbe "event-latch-and-dispatch:quint-loader-check"]

def_live_receipt executionResidencyGovernor "execution-residency-governor"
  sources: ["std/lease/execution-residency-governor.ss" @@ "4b0a08c2394e6eb909104932f69a6bfb"]
  spec:    ("dev/proofs/quint/execution_residency_governor_spec.qnt" @@ "19cec77e1adb7c486a54cd3917f02b54")
  oracle:  ("t/yanxu/Std/lease/execution-residency-governor-pure-pbt-test.ss" @@ "667e98feaf168b0a2c77584eb57de6e8")
  digest:  "d02612fd0cb017f7383cc69f055cade2"
  probes:  [conformanceProbe "execution-residency-governor:itf-conformance", faultKillProbe "execution-residency-governor:non-vacuity-fault-kill", optimizationRefuteProbe "execution-residency-governor:attack:exec-residency-high-pressure-stale-release-counterexample", goalAttackProbe "execution-residency-governor:goal:exec-residency-breaker-and-recycle-corner", goalAttackProbe "execution-residency-governor:goal:execution-residency-governor-master-safety", conformanceProbe "execution-residency-governor:quint-loader-check"]

def_live_receipt globalAtomicBoxCasRmw "global-atomic-box-cas-rmw"
  sources: ["std/ops/atomic-cell-ops.ss" @@ "3f5f453cacfe88a4a82ff9f2be24b8f1"]
  spec:    ("dev/proofs/quint/global_atomic_box_cas_rmw_safety_spec.qnt" @@ "5f720dc7cf3cc23ed789145de06b0ae3")
  oracle:  ("t/conformance/global-atomic-box-cas-rmw-itf-conformance.ss" @@ "cc3180d702a8272f483b08fec8c13669")
  digest:  "81f5b98135a7e0220202e84d910b0300"
  probes:  [conformanceProbe "global-atomic-box-cas-rmw:itf-conformance", faultKillProbe "global-atomic-box-cas-rmw:non-vacuity-fault-kill", boundaryKillProbe "global-atomic-box-cas-rmw:atomic-cell-ops-cas-and-header-bounds", backwardRefuteProbe "global-atomic-box-cas-rmw:attack:nonatomic-rmw-lost-update-race", concurrencyKillProbe "global-atomic-box-cas-rmw:concurrent-8thread-cas-rmw-and-allocator-storm", goalAttackProbe "global-atomic-box-cas-rmw:goal:cas-rmw-slot-cap-and-drain-corner", goalAttackProbe "global-atomic-box-cas-rmw:goal:zero-lost-update-or-dup-slot-regression"]

def_live_receipt globalAtomicFxboxAndLexicalCasRmw "global-atomic-fxbox-and-lexical-cas-rmw"
  sources: ["std/ops/atomic-cell-ops.ss" @@ "3f5f453cacfe88a4a82ff9f2be24b8f1", "server/wire/features/route-dispatch/objects.ss" @@ "c1780287161eab6b212cdacae3077f1f"]
  spec:    ("dev/proofs/quint/global_atomic_fxbox_and_lexical_cas_rmw_safety_spec.qnt" @@ "10d9a76338c487efea9658274c9f24eb")
  oracle:  ("t/conformance/global-atomic-fxbox-and-lexical-cas-rmw-itf-conformance.ss" @@ "6ac5da45b7c2ddbb04f83bed1f3df2b9")
  digest:  "9d8110603327282f2941bdcc075807f8"
  probes:  [conformanceProbe "global-atomic-fxbox-and-lexical-cas-rmw:itf-conformance", faultKillProbe "global-atomic-fxbox-and-lexical-cas-rmw:non-vacuity-fault-kill", backwardRefuteProbe "global-atomic-fxbox-and-lexical-cas-rmw:attack:fxbox-xor-lost-digest-race", concurrencyKillProbe "global-atomic-fxbox-and-lexical-cas-rmw:concurrent-8thread-fxbox-xor-and-route-storm", boundaryKillProbe "global-atomic-fxbox-and-lexical-cas-rmw:fxbox-cas-and-route-dispatch-bounds", goalAttackProbe "global-atomic-fxbox-and-lexical-cas-rmw:goal:fxbox-xor-clamp-route-and-fifo-corner", goalAttackProbe "global-atomic-fxbox-and-lexical-cas-rmw:goal:zero-lost-xor-or-double-pop-regression"]

def_live_receipt globalAtomicSingletonReplaceAndOrdering "global-atomic-singleton-replace-and-ordering"
  sources: ["std/ops/atomic-cell-ops.ss" @@ "3f5f453cacfe88a4a82ff9f2be24b8f1", "std/types/still-slab.ss" @@ "00d7fa618fe7485cd9a787e9673d4a4c"]
  spec:    ("dev/proofs/quint/global_atomic_singleton_replace_and_ordering_safety_spec.qnt" @@ "c5126d1c883ad5bf5c5b47e9bd71a36d")
  oracle:  ("t/conformance/global-atomic-singleton-replace-and-ordering-itf-conformance.ss" @@ "5cc7ac9327e9a8e7df82ce8646a3b193")
  digest:  "1d4e249dc4775e48b0a9eed0d48d207e"
  probes:  [conformanceProbe "global-atomic-singleton-replace-and-ordering:itf-conformance", faultKillProbe "global-atomic-singleton-replace-and-ordering:non-vacuity-fault-kill", backwardRefuteProbe "global-atomic-singleton-replace-and-ordering:attack:unlocked-lazy-singleton-split-brain-leak", concurrencyKillProbe "global-atomic-singleton-replace-and-ordering:concurrent-8thread-singleton-replace-and-yield-storm", goalAttackProbe "global-atomic-singleton-replace-and-ordering:goal:singleton-replace-phase-and-ordering-corner", goalAttackProbe "global-atomic-singleton-replace-and-ordering:goal:zero-singleton-leak-double-free-or-stale-read", boundaryKillProbe "global-atomic-singleton-replace-and-ordering:singleton-replace-phase-and-still-slab-bounds"]

def_live_receipt globalAtomicToctouAndOwnershipTake "global-atomic-toctou-and-ownership-take"
  sources: ["std/ops/atomic-cell-ops.ss" @@ "3f5f453cacfe88a4a82ff9f2be24b8f1", "std/protocols/objects.ss" @@ "edd9acb393ff01069fb5b5b4256e3a77"]
  spec:    ("dev/proofs/quint/global_atomic_toctou_and_ownership_take_safety_spec.qnt" @@ "ca2d6d31fe063b0852ef2c911926b42a")
  oracle:  ("t/conformance/global-atomic-toctou-and-ownership-take-itf-conformance.ss" @@ "532bad1a41c797ab7b2f8abe2c0c29d7")
  digest:  "55750f59688b05a8011952f4164f7491"
  probes:  [conformanceProbe "global-atomic-toctou-and-ownership-take:itf-conformance", faultKillProbe "global-atomic-toctou-and-ownership-take:non-vacuity-fault-kill", boundaryKillProbe "global-atomic-toctou-and-ownership-take:atomic-take-latch-watermark-and-lowered-bounds", backwardRefuteProbe "global-atomic-toctou-and-ownership-take:attack:unlocked-toctou-double-free-race", concurrencyKillProbe "global-atomic-toctou-and-ownership-take:concurrent-8thread-double-free-and-signal-storm", goalAttackProbe "global-atomic-toctou-and-ownership-take:goal:take-latch-watermark-flag-and-snap-corner", goalAttackProbe "global-atomic-toctou-and-ownership-take:goal:zero-double-free-or-watermark-regression"]

def_live_receipt globalSeqlockFenceSafety "global-seqlock-fence-safety"
  sources: ["std/types/still-slab.ss" @@ "00d7fa618fe7485cd9a787e9673d4a4c"]
  spec:    ("dev/proofs/quint/global_seqlock_fence_safety_spec.qnt" @@ "15d39a2628b317b56072846f6a1d254b")
  oracle:  ("t/conformance/global-seqlock-fence-safety-itf-conformance.ss" @@ "f2858334277b1d4441e47db4bff1615c")
  digest:  "3dfabe22eb6a6e6105572973c7dedd4e"
  probes:  [conformanceProbe "global-seqlock-fence-safety:itf-conformance", faultKillProbe "global-seqlock-fence-safety:non-vacuity-fault-kill", backwardRefuteProbe "global-seqlock-fence-safety:attack:unfenced-arm64-seqlock-load-sinking-torn-read", concurrencyKillProbe "global-seqlock-fence-safety:concurrent-8thread-seqlock-fence-storm", goalAttackProbe "global-seqlock-fence-safety:goal:seqlock-fenced-write-retry-and-clean-read-corner", goalAttackProbe "global-seqlock-fence-safety:goal:zero-torn-snapshot-or-arm64-reorder", boundaryKillProbe "global-seqlock-fence-safety:still-slab-seqlock-fences-and-bounds"]

def_live_receipt graphDiffMorphism "graph-diff-morphism"
  sources: ["std/algorithms/graph-diff-morphism.ss" @@ "6756e480a4836a7ccadd10dc63c06ae7"]
  spec:    ("dev/proofs/quint/non_autoregressive_graph_diff_morphism_spec.qnt" @@ "a5149ac1de021b74a7a4681fa2eed157")
  oracle:  ("t/yanxu/Std/std-wave-twenty-graph-diff-morphism-test.ss" @@ "2e3703613042e9ad31a67a1b7587167c")
  digest:  "393bc3519f97d3826760af51f87ce82a"
  probes:  [conformanceProbe "graph-diff-morphism:itf-conformance", faultKillProbe "graph-diff-morphism:non-vacuity-fault-kill", algebraicLawRefuteProbe "graph-diff-morphism:attack:graph-diff-overlapping-write-conflict", goalAttackProbe "graph-diff-morphism:goal:committed-morphism-corner", goalAttackProbe "graph-diff-morphism:goal:graph-morphism-safety", conformanceProbe "graph-diff-morphism:quint-loader-check"]

def_live_receipt hierarchicalLongHorizonResume "hierarchical-long-horizon-resume"
  sources: ["std/algorithms/long-horizon-resumable-branch-governor.ss" @@ "b889df845fe9c832992c7c90d47d5b8e"]
  spec:    ("dev/proofs/quint/hierarchical_long_horizon_resume_spec.qnt" @@ "7ae39284cd4171eb180accf982c2d1ba")
  oracle:  ("t/yanxu/Std/std-long-horizon-resumable-branch-governor-pbt-test.ss" @@ "3ad2d4998d3c3c9c40f30cd742838036")
  digest:  "d62d337703ee5ecf34d4b67a6e1abd29"
  probes:  [conformanceProbe "hierarchical-long-horizon-resume:itf-conformance", faultKillProbe "hierarchical-long-horizon-resume:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "hierarchical-long-horizon-resume:attack:hierarchical-ring-flat-memory-domination", goalAttackProbe "hierarchical-long-horizon-resume:goal:hierarchical-resume-master-invariants", conformanceProbe "hierarchical-long-horizon-resume:quint-loader-check"]

def_live_receipt hybridComputeOffloadRouter "hybrid-compute-offload-router"
  sources: ["std/lease/hybrid-compute-offload-router.ss" @@ "4a784ee4385a269c15d381bb9f94cbae"]
  spec:    ("dev/proofs/quint/hybrid_offload_bitplane_spec.qnt" @@ "ea09b8459a226440b418a1b74b134de1")
  oracle:  ("t/yanxu/Std/lease/hybrid-compute-offload-router-pure-pbt-test.ss" @@ "0a66164882728b69c9209cc9f7a89eff")
  digest:  "b95501b10c899cb6ddc5dca8830f60da"
  probes:  [conformanceProbe "hybrid-compute-offload-router:itf-conformance", faultKillProbe "hybrid-compute-offload-router:non-vacuity-fault-kill", optimizationRefuteProbe "hybrid-compute-offload-router:attack:hybrid-offload-naive-cold-p1-prefill-starve-counterexample", goalAttackProbe "hybrid-compute-offload-router:goal:bitplane-upgrade-cpu-lane-and-shed-corner", goalAttackProbe "hybrid-compute-offload-router:goal:hybrid-offload-bitplane-master-safety", conformanceProbe "hybrid-compute-offload-router:quint-loader-check"]

def_live_receipt jointToolEffectHandoffRewind "joint-tool-effect-handoff-rewind"
  sources: ["std/algorithms/tool-effect-and-causal-handoff.ss" @@ "7a747a0464d2fb7f8fdc6a08d6999744"]
  spec:    ("dev/proofs/quint/joint_tool_effect_handoff_rewind_spec.qnt" @@ "9d8b42c35a0981e5b3aab4fdd96b3b60")
  oracle:  ("t/yanxu/Std/algorithms/tool-effect-and-causal-handoff-pure-pbt-test.ss" @@ "a520dc33af28608a8a6e39d1ac7823ae")
  digest:  "1b7f9c71807411c769a479b8cf7f6731"
  probes:  [conformanceProbe "joint-tool-effect-handoff-rewind:itf-conformance", faultKillProbe "joint-tool-effect-handoff-rewind:non-vacuity-fault-kill", algebraicLawRefuteProbe "joint-tool-effect-handoff-rewind:attack:joint-tool-ghost-handoff-floor-breach-counterexample", goalAttackProbe "joint-tool-effect-handoff-rewind:goal:joint-tool-commit-reject-and-floor-breach-corner", goalAttackProbe "joint-tool-effect-handoff-rewind:goal:joint-tool-effect-handoff-rewind-master-safety", conformanceProbe "joint-tool-effect-handoff-rewind:quint-loader-check"]

def_live_receipt lineagePoolCoherency "lineage-pool-coherency"
  sources: ["std/algorithms/lineage-pool-core.ss" @@ "2c6d2e8ebe56e465f63c21cf88456768", "std/algorithms/lineage-pool.ss" @@ "d38f22c1b42443dd0dd208d56e93868d", "std/algorithms/lineage-pool-session.ss" @@ "aa9a1750a10346129e49d00dafdb122d"]
  spec:    ("dev/proofs/quint/lineage_pool_coherency_spec.qnt" @@ "14baec3d4ff3c073ffbb9d77f752acb4")
  oracle:  ("t/conformance/lineage-pool-coherency-itf-conformance.ss" @@ "a3185aee2889153e36e64b955289d704")
  digest:  "279ce8330855a935312ca3c875865405"
  probes:  [conformanceProbe "lineage-pool-coherency:itf-conformance", faultKillProbe "lineage-pool-coherency:non-vacuity-fault-kill", concurrencyKillProbe "lineage-pool-coherency:concurrent-seqlock-append-and-transitive-quarantine", boundaryKillProbe "lineage-pool-coherency:transitive-quarantine-evict-and-session-cleanup"]

def_live_receipt losslessGemvCegarPlanner "lossless-gemv-cegar-planner"
  sources: ["std/algorithms/lossless-gemv-cegar-planner.ss" @@ "9c58919f2e7214901b86951ca9ff0754"]
  spec:    ("dev/proofs/quint/coal_amx_cegar_serving_spec.qnt" @@ "643ca1eae23f61639ff490257ef3554c")
  oracle:  ("t/yanxu/Std/algorithms/lossless-gemv-cegar-planner-pure-pbt-test.ss" @@ "f249c68ad5afd91630710090e282b21e")
  digest:  "c682c177304fa02a9b8223114b25d085"
  probes:  [conformanceProbe "lossless-gemv-cegar-planner:itf-conformance", faultKillProbe "lossless-gemv-cegar-planner:non-vacuity-fault-kill", optimizationRefuteProbe "lossless-gemv-cegar-planner:attack:lossless-gemv-naive-uncoalesced-and-full-tail-counterexample", goalAttackProbe "lossless-gemv-cegar-planner:goal:coal-amx-cegar-master-safety", goalAttackProbe "lossless-gemv-cegar-planner:goal:coal-amx-cegar-wave-and-regime-corner", conformanceProbe "lossless-gemv-cegar-planner:quint-loader-check"]

def_live_receipt lowmemEnergyStillSlab "lowmem-energy-still-slab"
  sources: ["std/algorithms/lowmem-energy-store.ss" @@ "390c9882a74932d95184b18be302709c", "std/algorithms/lowmem-keyless-folding.ss" @@ "f0169c8f473f0b6ffd9d2b6e8a22a388", "std/algorithms/lowmem-asymmetric-silicon.ss" @@ "898adfc29a906592c9aa4ddb56481a7e", "std/algorithms/lowmem-pingpong-stream.ss" @@ "b5f2382d1b4200b394fdb85566042b36", "std/algorithms/single-node-lowmem-energy-engine.ss" @@ "fff2bf0b4f5b6d0300e68364304aa4b2"]
  spec:    ("dev/proofs/quint/hotpath_lowmem_closure_spec.qnt" @@ "a21e49510fb3d74f49a1acc47b0cac49")
  oracle:  ("t/yanxu/Std/std-wave-twentyseven-lowmem-energy-still-slab-test.ss" @@ "ce913ad349f8fbb00addab790dbd43a2")
  digest:  "97408f1325de1e8e922e70eca7cc4c7f"
  probes:  [conformanceProbe "lowmem-energy-still-slab:itf-conformance", faultKillProbe "lowmem-energy-still-slab:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "lowmem-energy-still-slab:attack:asymmetric-silicon-naive-cube-energy-dominance", goalAttackProbe "lowmem-energy-still-slab:goal:lowmem-closure-safety", conformanceProbe "lowmem-energy-still-slab:quint-loader-check"]

def_live_receipt marginCertifiedDepthExit "margin-certified-depth-exit"
  sources: ["std/algorithms/margin-certified-depth-exit.ss" @@ "3b7eeb164b7d75f7ebd614d096bbc94e"]
  spec:    ("dev/proofs/quint/margin_certified_depth_adaptive_exit_spec.qnt" @@ "29697e1f590f2fe30b5ded83ad5ca05c")
  oracle:  ("t/yanxu/Std/std-wave-twentysix-margin-certified-depth-exit-test.ss" @@ "5170e2612665e39dd19f3e454f514344")
  digest:  "c44aa8bb832fca49a747484b054660b2"
  probes:  [conformanceProbe "margin-certified-depth-exit:itf-conformance", faultKillProbe "margin-certified-depth-exit:non-vacuity-fault-kill", optimizationRefuteProbe "margin-certified-depth-exit:attack:mcde-naive-uncertified-early-exit", goalAttackProbe "margin-certified-depth-exit:goal:early-exit-savings-corner", goalAttackProbe "margin-certified-depth-exit:goal:zero-argmax-flip-safety", conformanceProbe "margin-certified-depth-exit:quint-loader-check"]

def_live_receipt pinSafeDeferredRetireCache "pin-safe-deferred-retire-cache"
  sources: ["std/cache/store.ss" @@ "35feabcd657e081fe7fcb7080db6da1c", "std/cache/policies.ss" @@ "c0fafe5c6dbcac039d4797cd0bc5b981"]
  spec:    ("dev/proofs/quint/pin_safe_deferred_retire_cache_spec.qnt" @@ "6a02de4235d3b78f4c459390de657661")
  oracle:  ("t/yanxu/Std/std-wave-eighteen-pin-safe-deferred-retire-cache-pbt-test.ss" @@ "892b7080bdc7793cc7eb58084ace89db")
  digest:  "6c7455eb7ee1c8d48ffbeb010c874969"
  probes:  [conformanceProbe "pin-safe-deferred-retire-cache:itf-conformance", faultKillProbe "pin-safe-deferred-retire-cache:non-vacuity-fault-kill", goalAttackProbe "pin-safe-deferred-retire-cache:goal:deferred-retire-pin-corner", goalAttackProbe "pin-safe-deferred-retire-cache:goal:pin-safe-conservation-safety", conformanceProbe "pin-safe-deferred-retire-cache:quint-loader-check"]

def_live_receipt residencyBorrowHeadroom "residency-borrow-headroom"
  sources: ["std/lease/residency-headroom.ss" @@ "195e5e2afc58274af950b02c4e3a287f"]
  spec:    ("dev/proofs/quint/residency_borrow_headroom_and_epoch_lease_spec.qnt" @@ "e202475f74a1cad3f087d4fa7ca400be")
  oracle:  ("t/yanxu/Std/lease/residency-headroom-pure-pbt-test.ss" @@ "72f5157c405894b1ea87b5a555d36fa1")
  digest:  "e51fbb1bfba12f6fc9891673136897a7"
  probes:  [conformanceProbe "residency-borrow-headroom:itf-conformance", faultKillProbe "residency-borrow-headroom:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "residency-borrow-headroom:attack:residency-headroom-naive-warn-aux-counterexample", goalAttackProbe "residency-borrow-headroom:goal:residency-borrow-headroom-master-safety", goalAttackProbe "residency-borrow-headroom:goal:residency-borrow-hibernate-and-burn-corner", conformanceProbe "residency-borrow-headroom:quint-loader-check"]

def_live_receipt resumableWiringAndHolographicMoe "resumable-wiring-and-holographic-moe"
  sources: ["std/algorithms/resumable-wiring-and-holographic-moe-policy.ss" @@ "66981cdaa9c646db5180b8541523a74a"]
  spec:    ("dev/proofs/quint/resumable_wiring_and_holographic_moe_spec.qnt" @@ "69ff323d7f7fd4d3fff7027133662228")
  oracle:  ("t/conformance/resumable-wiring-and-holographic-moe-itf-conformance.ss" @@ "4d7a545185ab15a77aac379339bb877b")
  digest:  "4edb86bd3a6c8c63cb6552e88e21b0fd"
  probes:  [conformanceProbe "resumable-wiring-and-holographic-moe:itf-conformance", faultKillProbe "resumable-wiring-and-holographic-moe:non-vacuity-fault-kill", backwardRefuteProbe "resumable-wiring-and-holographic-moe:attack:dense-or-inflight-holographic-moe-attach", backwardRefuteProbe "resumable-wiring-and-holographic-moe:attack:double-turn-release-underflow", backwardRefuteProbe "resumable-wiring-and-holographic-moe:attack:resume-wiring-during-active-turn-or-cancel", backwardReachProbe "resumable-wiring-and-holographic-moe:attack:safe-resumable-wiring-and-holographic-moe", backwardRefuteProbe "resumable-wiring-and-holographic-moe:attack:session-close-leaks-holographic-buffers", goalAttackProbe "resumable-wiring-and-holographic-moe:goal:reach-resumed-wiring-holographic-sync-and-clean-close", goalAttackProbe "resumable-wiring-and-holographic-moe:goal:resumable-wiring-and-holographic-moe-master-invariants"]

def_live_receipt reversibleEpistemicContinuation "reversible-epistemic-continuation"
  sources: ["std/algorithms/reversible-epistemic-continuation.ss" @@ "9ea46880b0613c3dca16cc11e70d2d63"]
  spec:    ("dev/proofs/quint/reversible_epistemic_continuation_spec.qnt" @@ "e2a047d5e407349c0592e387280178b3")
  oracle:  ("t/yanxu/Std/std-wave-eighteen-reversible-continuation-and-fast-collapse-test.ss" @@ "a5c4a594b160c65ec1862272f91f21c8")
  digest:  "0816537fcf2f15aefee34d361b4bf797"
  probes:  [conformanceProbe "reversible-epistemic-continuation:itf-conformance", faultKillProbe "reversible-epistemic-continuation:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "reversible-epistemic-continuation:attack:reversible-cone-rewind-vs-full-recompute-cost", goalAttackProbe "reversible-epistemic-continuation:goal:cone-rewind-corner", goalAttackProbe "reversible-epistemic-continuation:goal:reversible-continuation-safety", conformanceProbe "reversible-epistemic-continuation:quint-loader-check"]

def_live_receipt selfEvolvingVerifier "self-evolving-verifier"
  sources: ["std/algorithms/self-evolving-verifier.ss" @@ "3b8c859490942efeea0a7ab0e28db2db"]
  spec:    ("dev/proofs/quint/self_evolving_oracle_godel_boundary_spec.qnt" @@ "d8e0368f57173d7db8b9ed7d07d91b90")
  oracle:  ("t/yanxu/Std/std-wave-twentytwo-self-evolving-verifier-test.ss" @@ "8cf856245a7c16b167c8771ac2762d34")
  digest:  "62208234dd03e2be2c6cce61ed5ff9e6"
  probes:  [conformanceProbe "self-evolving-verifier:itf-conformance", faultKillProbe "self-evolving-verifier:non-vacuity-fault-kill", goalAttackProbe "self-evolving-verifier:goal:reward-hack-blocked-corner", goalAttackProbe "self-evolving-verifier:goal:root-tcb-godel-safety", conformanceProbe "self-evolving-verifier:quint-loader-check"]

def_live_receipt semanticResidualTransport "semantic-residual-transport"
  sources: ["std/algorithms/semantic-residual-transport.ss" @@ "294a0238c41ed2be99bc5b74ca775815"]
  spec:    ("dev/proofs/quint/semantic_residual_compression_transport_spec.qnt" @@ "d9e467a5046665fcc010228780f80de1")
  oracle:  ("t/yanxu/Std/std-wave-twentythree-semantic-residual-transport-test.ss" @@ "004dbc952defe570005fdabc3b0b4246")
  digest:  "daab3bce9727a87a77428ca3c26f6fcd"
  probes:  [conformanceProbe "semantic-residual-transport:itf-conformance", faultKillProbe "semantic-residual-transport:non-vacuity-fault-kill", goalAttackProbe "semantic-residual-transport:goal:residual-transport-safety", conformanceProbe "semantic-residual-transport:quint-loader-check"]

def_live_receipt seqlockConsistentAbPackstoreAtomicHydrate "seqlock-consistent-ab-packstore-atomic-hydrate"
  sources: ["std/algorithms/epistemic-slab-packstore.ss" @@ "d84bc64be0525457ec7d9803eac8cc11", "std/algorithms/epistemic-decision-packstore.ss" @@ "c743618611adb8f915087b1f825f627b"]
  spec:    ("dev/proofs/quint/seqlock_consistent_ab_packstore_atomic_hydrate_spec.qnt" @@ "b77b00b0a38773e0404990de117ce67a")
  oracle:  ("t/yanxu/Std/std-wave-twenty-seqlock-ab-packstore-atomic-hydrate-pbt-test.ss" @@ "fef5c4f115f28a94e46206b0c2d688a0")
  digest:  "13f28637af97f6c170fff76de000b368"
  probes:  [conformanceProbe "seqlock-consistent-ab-packstore-atomic-hydrate:itf-conformance", faultKillProbe "seqlock-consistent-ab-packstore-atomic-hydrate:non-vacuity-fault-kill", optimizationRefuteProbe "seqlock-consistent-ab-packstore-atomic-hydrate:attack:seqlock-ab-naive-fallback", goalAttackProbe "seqlock-consistent-ab-packstore-atomic-hydrate:goal:ab-sidecar-fallback-corner", goalAttackProbe "seqlock-consistent-ab-packstore-atomic-hydrate:goal:seqlock-ab-packstore-safety", conformanceProbe "seqlock-consistent-ab-packstore-atomic-hydrate:quint-loader-check"]

def_live_receipt servingAccelerationConvergence "serving-acceleration-convergence"
  sources: ["std/algorithms/serving-acceleration-policy.ss" @@ "8dcb2c1b2513355ce13ac45ac6696701"]
  spec:    ("dev/proofs/quint/serving_acceleration_convergence_spec.qnt" @@ "d77c5ebbf2236706839f9b23d9f0b9b8")
  oracle:  ("t/conformance/serving-acceleration-convergence-itf-conformance.ss" @@ "0dd5b02a234bee50aabf4fc1b01bb980")
  digest:  "fb8b78c73317cd3cd496feb4def099f9"
  probes:  [conformanceProbe "serving-acceleration-convergence:itf-conformance", faultKillProbe "serving-acceleration-convergence:non-vacuity-fault-kill", backwardRefuteProbe "serving-acceleration-convergence:attack:active-turn-or-moe-arena-upgrade-stall", backwardReachProbe "serving-acceleration-convergence:attack:converged-serving-session", backwardRefuteProbe "serving-acceleration-convergence:attack:cross-model-jit-contamination", backwardRefuteProbe "serving-acceleration-convergence:attack:deferred-dense-arena-stuck-unupgraded", backwardRefuteProbe "serving-acceleration-convergence:attack:stochastic-or-overflow-jit-graft", goalAttackProbe "serving-acceleration-convergence:goal:reach-deferred-dense-arena-quiescent-upgrade", goalAttackProbe "serving-acceleration-convergence:goal:serving-acceleration-master-invariants"]

def_live_receipt shannonEntropyTreeGovernor "shannon-entropy-tree-governor"
  sources: ["std/algorithms/entropy-tree-governor.ss" @@ "1f1b996761e47ead6c07333e32a407ff"]
  spec:    ("dev/proofs/quint/shannon-entropy-bpat/entropy_gate_and_lazy_tape_spec.qnt" @@ "4c15aae108b68819a96760b52fe60367")
  oracle:  ("t/yanxu/Std/algorithms/entropy-tree-governor-pure-pbt-test.ss" @@ "9fad4d04f6971a2826b637c6f2ab8d79")
  digest:  "696e1a9e551d693a7e2e1dc9c5a9798b"
  probes:  [conformanceProbe "shannon-entropy-tree-governor:itf-conformance", faultKillProbe "shannon-entropy-tree-governor:non-vacuity-fault-kill", optimizationRefuteProbe "shannon-entropy-tree-governor:attack:entropy-governor-maxwell-demon-observer-breach-counterexample", goalAttackProbe "shannon-entropy-tree-governor:goal:entropy-governor-high-surprisal-and-lazy-flush-corner", goalAttackProbe "shannon-entropy-tree-governor:goal:entropy-governor-lazy-tape-master-safety", conformanceProbe "shannon-entropy-tree-governor:quint-loader-check"]

def_live_receipt singleMachineMemoryFloorResidency "single-machine-memory-floor-residency"
  sources: ["std/lease/memory-floor-governor.ss" @@ "32f7e32bbdd49f481b0507d3ceeb81dc", "std/lease/memory-floor-reclaim.ss" @@ "1dd0ed0005f0dea8a530cae2c04a67d9"]
  spec:    ("dev/proofs/quint/single_machine_memory_floor_residency_spec.qnt" @@ "451a556be98e1e15d104e3d6c737a5fb")
  oracle:  ("t/yanxu/Std/lease/memory-floor-residency-pbt-test.ss" @@ "1ca231079c432775a755dd306eff7068")
  digest:  "c389634c9e82375e18829fdfa94a49ee"
  probes:  [conformanceProbe "single-machine-memory-floor-residency:itf-conformance", faultKillProbe "single-machine-memory-floor-residency:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "single-machine-memory-floor-residency:attack:memory-floor-naive-static-oversubscribe-counterexample", goalAttackProbe "single-machine-memory-floor-residency:goal:memory-floor-aux-hibernate-and-primary-corner", goalAttackProbe "single-machine-memory-floor-residency:goal:memory-floor-master-safety", conformanceProbe "single-machine-memory-floor-residency:quint-loader-check"]

def_live_receipt singleNodeLowmemEnergyEngine "single-node-lowmem-energy-engine"
  sources: ["std/algorithms/single-node-lowmem-energy-engine.ss" @@ "fff2bf0b4f5b6d0300e68364304aa4b2"]
  spec:    ("dev/proofs/quint/asymmetric_silicon_energy_optimal_lowering_spec.qnt" @@ "4e62eb1494ce5c6284b1d2821571f7c7")
  oracle:  ("t/yanxu/Std/std-single-node-lowmem-energy-pbt-test.ss" @@ "8bf1459378426ea132a14ca5254590ce")
  digest:  "a412b0e0f26fb6d5c4944c19f0c9c3af"
  probes:  [conformanceProbe "single-node-lowmem-energy-engine:itf-conformance", faultKillProbe "single-node-lowmem-energy-engine:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "single-node-lowmem-energy-engine:attack:asymmetric-silicon-naive-cube-energy-dominance", goalAttackProbe "single-node-lowmem-energy-engine:goal:asymmetric-cube-vector-routing-corner", goalAttackProbe "single-node-lowmem-energy-engine:goal:asymmetric-silicon-energy-safety", conformanceProbe "single-node-lowmem-energy-engine:quint-loader-check"]

def_live_receipt sliceResidencyGovernor "slice-residency-governor"
  sources: ["std/lease/slice-residency-governor.ss" @@ "8295a037b19178a0572115647f532fba"]
  spec:    ("dev/proofs/quint/slice_residency_governor_spec.qnt" @@ "2354605c8110fa6e81576cf125b2bac7")
  oracle:  ("t/conformance/slice-residency-governor-itf-conformance.ss" @@ "002b15c286f49f2da45caacc107df1c7")
  digest:  "293d40e33d32296c1d419ad3c102e180"
  probes:  [conformanceProbe "slice-residency-governor:itf-conformance", faultKillProbe "slice-residency-governor:non-vacuity-fault-kill", backwardRefuteProbe "slice-residency-governor:attack:buggy-open-sram-leak", concurrencyKillProbe "slice-residency-governor:concurrent-telemetry-and-horizon-probe-swap", boundaryKillProbe "slice-residency-governor:footprint-guard-mode-lattice-and-caps", goalAttackProbe "slice-residency-governor:goal:open-breaker-reclaim-corner", goalAttackProbe "slice-residency-governor:goal:zero-post-trip-exec-and-0ulp"]

def_live_receipt sparseExpertResidency "sparse-expert-residency"
  sources: ["std/lease/sparse-expert-residency.ss" @@ "69b5f47276cce24d2977ad0aeb64375a"]
  spec:    ("dev/proofs/quint/sparse_expert_residency_spec.qnt" @@ "4af518d5823f32c3485d481afae38053")
  oracle:  ("t/yanxu/Std/lease/sparse-expert-residency-pure-pbt-test.ss" @@ "5da92fd9ef0acbc7050c0021124c7c9f")
  digest:  "6688b10a5b4372ba31f2b2608a4059dd"
  probes:  [conformanceProbe "sparse-expert-residency:itf-conformance", faultKillProbe "sparse-expert-residency:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "sparse-expert-residency:attack:sparse-expert-naive-pinned-evict-counterexample", goalAttackProbe "sparse-expert-residency:goal:sparse-expert-residency-master-safety", goalAttackProbe "sparse-expert-residency:goal:sparse-expert-wave-pin-and-pressure-shift-corner", conformanceProbe "sparse-expert-residency:quint-loader-check"]

def_live_receipt stdEpistemicFrontier "std-epistemic-frontier"
  sources: ["std/algorithms/epistemic-frontier-kernels.ss" @@ "69fe8b2c9f40a35af2fd8d675cb10e03"]
  spec:    ("dev/proofs/quint/frontier_depth_exit_vsync_closure_spec.qnt" @@ "3c1712ca21fff76ab69718c046855194")
  oracle:  ("t/yanxu/Std/std-epistemic-frontier-pbt-test.ss" @@ "ed7804ab976694073cb95c94c6f659ba")
  digest:  "3129c7fc2dc791f556d3197c7350e3a3"
  probes:  [conformanceProbe "std-epistemic-frontier:itf-conformance", faultKillProbe "std-epistemic-frontier:non-vacuity-fault-kill", optimizationRefuteProbe "std-epistemic-frontier:attack:depth-exit-margin-tightness", goalAttackProbe "std-epistemic-frontier:goal:frontier-depth-exit-vsync-master-invariants", conformanceProbe "std-epistemic-frontier:quint-loader-check"]

def_live_receipt stdEpistemicSyncGovernor "std-epistemic-sync-governor"
  sources: ["std/algorithms/epistemic-sync-governor.ss" @@ "fc2f8645f31b9be10f384b2f69052d1b"]
  spec:    ("dev/proofs/quint/std_epistemic_sync_spec.qnt" @@ "f34e95e17cb0f3d7fa350dd286da7a80")
  oracle:  ("t/yanxu/Std/algorithms/epistemic-sync-governor-pure-pbt-test.ss" @@ "43ca48e3887626a391ab4336023aee94")
  digest:  "3038dec1e00802efa1f6615432dfb798"
  probes:  [conformanceProbe "std-epistemic-sync-governor:itf-conformance", faultKillProbe "std-epistemic-sync-governor:non-vacuity-fault-kill", theoreticalBoundRefuteProbe "std-epistemic-sync-governor:attack:std-sync-symlink-neg-offset-counterexample", goalAttackProbe "std-epistemic-sync-governor:goal:std-epistemic-sync-master-safety", goalAttackProbe "std-epistemic-sync-governor:goal:std-sync-tlb-pack-vm-bundle-corner", conformanceProbe "std-epistemic-sync-governor:quint-loader-check"]

def_live_receipt stdLeaseLedger "std-lease-ledger"
  sources: ["std/lease/ledger.ss" @@ "930c57f31c0c78329f2bfd7d54266c0d"]
  spec:    ("dev/proofs/quint/std_lease_domain_and_headroom_spec.qnt" @@ "4cf8fbb839a3047dcad0265664ed830f")
  oracle:  ("t/yanxu/Std/global-spinlock-free-algorithms-and-lease-test.ss" @@ "763e82c4b2458540922fac51f3f9fea2")
  digest:  "d44badfb9fa12abebe695e1b8e8da6b7"
  probes:  [conformanceProbe "std-lease-ledger:itf-conformance", faultKillProbe "std-lease-ledger:non-vacuity-fault-kill", goalAttackProbe "std-lease-ledger:goal:double-release-blocked-corner", goalAttackProbe "std-lease-ledger:goal:lease-conservation-master-safety", conformanceProbe "std-lease-ledger:quint-loader-check"]

def_live_receipt stdSyncChannelConvergence "std-sync-channel-convergence"
  sources: ["std/algorithms/content-packstore.ss" @@ "3a7fe71300727dbcaccdb6a1e387b76a", "std/algorithms/epistemic-tlb-slab.ss" @@ "dbe7aff5aea278af5b90d56a25ea5ff4"]
  spec:    ("dev/proofs/quint/std_sync_channel_convergence_spec.qnt" @@ "98122f78d4a64e9574381f5319a36af0")
  oracle:  ("t/yanxu/Std/std-sync-channel-convergence-pbt-test.ss" @@ "2f0c8fc6b4ef25d95f5c054e9c633545")
  digest:  "c2be02334a5139bd5c540c904833f619"
  probes:  [conformanceProbe "std-sync-channel-convergence:itf-conformance", faultKillProbe "std-sync-channel-convergence:non-vacuity-fault-kill", goalAttackProbe "std-sync-channel-convergence:goal:bundle-publish-and-worker-drain-corner", goalAttackProbe "std-sync-channel-convergence:goal:zero-deadlock-alias-or-torn-read-safety", conformanceProbe "std-sync-channel-convergence:quint-loader-check"]

def_live_receipt stillArenaShmRing "still-arena-shm-ring"
  sources: ["std/algorithms/still-ring-slab.ss" @@ "753bf0ac4689d9b05109c695967f1cef"]
  spec:    ("dev/proofs/quint/still_arena_shm_ring_lifecycle_spec.qnt" @@ "7e3351046bf7c4e304168b5465254aba")
  oracle:  ("t/yanxu/Std/algorithms/still-ring-slab-pure-pbt-test.ss" @@ "0218d94c56b90cc1602f1b39854a2b1a")
  digest:  "472bfbbc483cdd0f09440fbc43ffa1e9"
  probes:  [conformanceProbe "still-arena-shm-ring:itf-conformance", faultKillProbe "still-arena-shm-ring:non-vacuity-fault-kill", algebraicLawRefuteProbe "still-arena-shm-ring:attack:still-ring-unaligned-stride-and-overflow-counterexample", goalAttackProbe "still-arena-shm-ring:goal:still-arena-ring-seal-and-close-corner", goalAttackProbe "still-arena-shm-ring:goal:still-arena-shm-ring-master-safety", conformanceProbe "still-arena-shm-ring:quint-loader-check"]

def_live_receipt turnQuiescentConfigGovernor "turn-quiescent-config-governor"
  sources: ["std/algorithms/turn-quiescent-config-governor.ss" @@ "447d0e9846e63b6b4e557e7fb86ef39e"]
  spec:    ("dev/proofs/quint/turn_quiescent_config_shadow_evolution_spec.qnt" @@ "240e471b45b56d14818e49aec1a360ed")
  oracle:  ("t/conformance/turn-quiescent-itf-conformance.ss" @@ "964bbba6ede48b3dd52ee26e6312cf54")
  digest:  "eb68861b24a54191aa83edecaaa63ff5"
  probes:  [conformanceProbe "turn-quiescent-config-governor:itf-conformance", faultKillProbe "turn-quiescent-config-governor:non-vacuity-fault-kill"]

def_live_receipt unifiedDecisionPackstoreEscalation "unified-decision-packstore-escalation"
  sources: ["std/algorithms/epistemic-decision-packstore.ss" @@ "c743618611adb8f915087b1f825f627b", "std/algorithms/decision-head-uma-lease-governor.ss" @@ "7a8ca9fe396683925c29c4cf1b0853bf"]
  spec:    ("dev/proofs/quint/unified_decision_escalation_packstore_spec.qnt" @@ "1fd813141be6760d52e2b74b63be404f")
  oracle:  ("t/yanxu/Std/std-decision-packstore-and-uma-lease-pbt-test.ss" @@ "30f4451a59607c0993273408765c8476")
  digest:  "15d4641edf6394cd404dadddb50fc0eb"
  probes:  [conformanceProbe "unified-decision-packstore-escalation:itf-conformance", faultKillProbe "unified-decision-packstore-escalation:non-vacuity-fault-kill", goalAttackProbe "unified-decision-packstore-escalation:goal:cold-start-hydrate-corner", goalAttackProbe "unified-decision-packstore-escalation:goal:cross-plane-packstore-safety", conformanceProbe "unified-decision-packstore-escalation:quint-loader-check"]

def_live_receipt weightWiringAndAttentionCert "weight-wiring-and-attention-cert"
  sources: ["std/algorithms/weight-wiring-and-attention-cert-policy.ss" @@ "ec83bd2a3e4d52acb662efc32dee19dd"]
  spec:    ("dev/proofs/quint/weight_wiring_and_attention_cert_spec.qnt" @@ "5ece27b71595ce58135d1b10fe551864")
  oracle:  ("t/conformance/weight-wiring-and-attention-cert-itf-conformance.ss" @@ "48e28dfe93a4807318133b119388c841")
  digest:  "f80a1c4db8f504476468c717c8ba8b1a"
  probes:  [conformanceProbe "weight-wiring-and-attention-cert:itf-conformance", faultKillProbe "weight-wiring-and-attention-cert:non-vacuity-fault-kill", backwardRefuteProbe "weight-wiring-and-attention-cert:attack:non-zero-ulp-or-active-turn-cert-upgrade", backwardRefuteProbe "weight-wiring-and-attention-cert:attack:oversized-entropy-sensor-or-invalid-map", backwardRefuteProbe "weight-wiring-and-attention-cert:attack:prefetch-during-active-turn-or-low-ram", backwardReachProbe "weight-wiring-and-attention-cert:attack:safe-shared-wiring-and-cert-convergence", backwardRefuteProbe "weight-wiring-and-attention-cert:attack:uaf-close-during-active-prefetch", goalAttackProbe "weight-wiring-and-attention-cert:goal:reach-shared-wiring-and-zero-ulp-cert-convergence", goalAttackProbe "weight-wiring-and-attention-cert:goal:weight-wiring-and-cert-master-invariants"]


def allLiveSubjects : List CodeSubject :=
  [ ascentFederatedLineageOracleSubject, bitemporalCausalIrAdversarialSubject, bitemporalFederatedLineageSubject, epistemicBpatUnifiedCoordinatorSubject, epistemicCausalCutAdmissionSubject, epistemicContextDrafterSubject, epistemicDeltaCompactionFocalSubject, epistemicDeltaSedimentHoloSubject, epistemicMemoryBeliefRevisionSubject, epistemicMvccSexprInterlockSubject, epistemicScaleFreeClosureSubject, epistemicSedimentationGrapharSubject, lineageEvidenceCausalQualitySubject, longHorizonLineageCoordinatorSubject, physicalGrapharWorklistDredSubject, protoAscentTcDynamicDslSubject, reasoningEpistemicSyncSubject, thinkRiskConformalSemiringSubject, globalAtomicCellZeroRawBoxSubject, actorDirectForwardDispatchSubject, adaptiveSupervisedActorSubject, concurrencyPoolActorTeardownSubject, directReplyQuorumAndFenceSubject, fiberContinuationActorExecutorSubject, lockfreeTopicAndAffinityDirectorySubject, microStreamBrokerSubject, bankedGdnPoolAndSafeQuotientSubject, epistemicTraceJitGossipSubject, geometricWaveHorizonSubject, prewarmEgraphAutolockSubject, actorDataPlaneLifecycleSubject, emmuKvBranchStealTableSubject, emmuKvTierDiskStoreSubject, emmuKvTierDramBankSubject, emmuSeqlockDirectoryAtomicHydrateSubject, lazyOverclockGovernanceSubject, meshResidencyGovernorSubject, clusterRouterEppLifecycleSubject, clusterTrafficGovernanceSyncSubject, globalPooSlotAtomicCellSubject, meshGatewaySyncLifecycleSubject, stateHandoffSyncAndSealSubject, ascentMonotonicLongHorizonFixpointSubject, breakerBirthAndSseFramingSubject, byteDfaBpeJumpRefinementSubject, byzantineEpistemicMeshSubject, cartridgeRevocationCoherencySubject, chatTurnPrefixAndWorkerLifecycleSubject, coherentServingLeaseGovernorSubject, coldBootAndMmapPrefillSubject, counterfactualCausalRefutationSubject, crossRepoProofCarryingCartridgeSubject, dispatchResidencyGovernorSubject, emmuKvFabricSessionSubject, emmuStratifiedQuantCowSubject, emmuStreamingFabricCodecSubject, entropyFeedbackTelemetrySubject, epistemicDecisionCollapseSubject, epistemicFabricGovernorSubject, epistemicGainCalibrationGovernorSubject, epistemicSiliconSynthesisSubject, epistemicStateAlgebraSubject, eventLatchAndDispatchSubject, executionResidencyGovernorSubject, globalAtomicBoxCasRmwSubject, globalAtomicFxboxAndLexicalCasRmwSubject, globalAtomicSingletonReplaceAndOrderingSubject, globalAtomicToctouAndOwnershipTakeSubject, globalSeqlockFenceSafetySubject, graphDiffMorphismSubject, hierarchicalLongHorizonResumeSubject, hybridComputeOffloadRouterSubject, jointToolEffectHandoffRewindSubject, lineagePoolCoherencySubject, losslessGemvCegarPlannerSubject, lowmemEnergyStillSlabSubject, marginCertifiedDepthExitSubject, pinSafeDeferredRetireCacheSubject, residencyBorrowHeadroomSubject, resumableWiringAndHolographicMoeSubject, reversibleEpistemicContinuationSubject, selfEvolvingVerifierSubject, semanticResidualTransportSubject, seqlockConsistentAbPackstoreAtomicHydrateSubject, servingAccelerationConvergenceSubject, shannonEntropyTreeGovernorSubject, singleMachineMemoryFloorResidencySubject, singleNodeLowmemEnergyEngineSubject, sliceResidencyGovernorSubject, sparseExpertResidencySubject, stdEpistemicFrontierSubject, stdEpistemicSyncGovernorSubject, stdLeaseLedgerSubject, stdSyncChannelConvergenceSubject, stillArenaShmRingSubject, turnQuiescentConfigGovernorSubject, unifiedDecisionPackstoreEscalationSubject, weightWiringAndAttentionCertSubject ]

def allLiveEntries : List CodeBoundEntry :=
  [ ascentFederatedLineageOracleEntry, bitemporalCausalIrAdversarialEntry, bitemporalFederatedLineageEntry, epistemicBpatUnifiedCoordinatorEntry, epistemicCausalCutAdmissionEntry, epistemicContextDrafterEntry, epistemicDeltaCompactionFocalEntry, epistemicDeltaSedimentHoloEntry, epistemicMemoryBeliefRevisionEntry, epistemicMvccSexprInterlockEntry, epistemicScaleFreeClosureEntry, epistemicSedimentationGrapharEntry, lineageEvidenceCausalQualityEntry, longHorizonLineageCoordinatorEntry, physicalGrapharWorklistDredEntry, protoAscentTcDynamicDslEntry, reasoningEpistemicSyncEntry, thinkRiskConformalSemiringEntry, globalAtomicCellZeroRawBoxEntry, actorDirectForwardDispatchEntry, adaptiveSupervisedActorEntry, concurrencyPoolActorTeardownEntry, directReplyQuorumAndFenceEntry, fiberContinuationActorExecutorEntry, lockfreeTopicAndAffinityDirectoryEntry, microStreamBrokerEntry, bankedGdnPoolAndSafeQuotientEntry, epistemicTraceJitGossipEntry, geometricWaveHorizonEntry, prewarmEgraphAutolockEntry, actorDataPlaneLifecycleEntry, emmuKvBranchStealTableEntry, emmuKvTierDiskStoreEntry, emmuKvTierDramBankEntry, emmuSeqlockDirectoryAtomicHydrateEntry, lazyOverclockGovernanceEntry, meshResidencyGovernorEntry, clusterRouterEppLifecycleEntry, clusterTrafficGovernanceSyncEntry, globalPooSlotAtomicCellEntry, meshGatewaySyncLifecycleEntry, stateHandoffSyncAndSealEntry, ascentMonotonicLongHorizonFixpointEntry, breakerBirthAndSseFramingEntry, byteDfaBpeJumpRefinementEntry, byzantineEpistemicMeshEntry, cartridgeRevocationCoherencyEntry, chatTurnPrefixAndWorkerLifecycleEntry, coherentServingLeaseGovernorEntry, coldBootAndMmapPrefillEntry, counterfactualCausalRefutationEntry, crossRepoProofCarryingCartridgeEntry, dispatchResidencyGovernorEntry, emmuKvFabricSessionEntry, emmuStratifiedQuantCowEntry, emmuStreamingFabricCodecEntry, entropyFeedbackTelemetryEntry, epistemicDecisionCollapseEntry, epistemicFabricGovernorEntry, epistemicGainCalibrationGovernorEntry, epistemicSiliconSynthesisEntry, epistemicStateAlgebraEntry, eventLatchAndDispatchEntry, executionResidencyGovernorEntry, globalAtomicBoxCasRmwEntry, globalAtomicFxboxAndLexicalCasRmwEntry, globalAtomicSingletonReplaceAndOrderingEntry, globalAtomicToctouAndOwnershipTakeEntry, globalSeqlockFenceSafetyEntry, graphDiffMorphismEntry, hierarchicalLongHorizonResumeEntry, hybridComputeOffloadRouterEntry, jointToolEffectHandoffRewindEntry, lineagePoolCoherencyEntry, losslessGemvCegarPlannerEntry, lowmemEnergyStillSlabEntry, marginCertifiedDepthExitEntry, pinSafeDeferredRetireCacheEntry, residencyBorrowHeadroomEntry, resumableWiringAndHolographicMoeEntry, reversibleEpistemicContinuationEntry, selfEvolvingVerifierEntry, semanticResidualTransportEntry, seqlockConsistentAbPackstoreAtomicHydrateEntry, servingAccelerationConvergenceEntry, shannonEntropyTreeGovernorEntry, singleMachineMemoryFloorResidencyEntry, singleNodeLowmemEnergyEngineEntry, sliceResidencyGovernorEntry, sparseExpertResidencyEntry, stdEpistemicFrontierEntry, stdEpistemicSyncGovernorEntry, stdLeaseLedgerEntry, stdSyncChannelConvergenceEntry, stillArenaShmRingEntry, turnQuiescentConfigGovernorEntry, unifiedDecisionPackstoreEscalationEntry, weightWiringAndAttentionCertEntry ]

theorem all_live_subjects_bound :
    allLiveSubjects.all CodeSubject.boundToRealCode = true := by
  simp [allLiveSubjects, ascentFederatedLineageOracle_subject_bound, bitemporalCausalIrAdversarial_subject_bound, bitemporalFederatedLineage_subject_bound, epistemicBpatUnifiedCoordinator_subject_bound, epistemicCausalCutAdmission_subject_bound, epistemicContextDrafter_subject_bound, epistemicDeltaCompactionFocal_subject_bound, epistemicDeltaSedimentHolo_subject_bound, epistemicMemoryBeliefRevision_subject_bound, epistemicMvccSexprInterlock_subject_bound, epistemicScaleFreeClosure_subject_bound, epistemicSedimentationGraphar_subject_bound, lineageEvidenceCausalQuality_subject_bound, longHorizonLineageCoordinator_subject_bound, physicalGrapharWorklistDred_subject_bound, protoAscentTcDynamicDsl_subject_bound, reasoningEpistemicSync_subject_bound, thinkRiskConformalSemiring_subject_bound, globalAtomicCellZeroRawBox_subject_bound, actorDirectForwardDispatch_subject_bound, adaptiveSupervisedActor_subject_bound, concurrencyPoolActorTeardown_subject_bound, directReplyQuorumAndFence_subject_bound, fiberContinuationActorExecutor_subject_bound, lockfreeTopicAndAffinityDirectory_subject_bound, microStreamBroker_subject_bound, bankedGdnPoolAndSafeQuotient_subject_bound, epistemicTraceJitGossip_subject_bound, geometricWaveHorizon_subject_bound, prewarmEgraphAutolock_subject_bound, actorDataPlaneLifecycle_subject_bound, emmuKvBranchStealTable_subject_bound, emmuKvTierDiskStore_subject_bound, emmuKvTierDramBank_subject_bound, emmuSeqlockDirectoryAtomicHydrate_subject_bound, lazyOverclockGovernance_subject_bound, meshResidencyGovernor_subject_bound, clusterRouterEppLifecycle_subject_bound, clusterTrafficGovernanceSync_subject_bound, globalPooSlotAtomicCell_subject_bound, meshGatewaySyncLifecycle_subject_bound, stateHandoffSyncAndSeal_subject_bound, ascentMonotonicLongHorizonFixpoint_subject_bound, breakerBirthAndSseFraming_subject_bound, byteDfaBpeJumpRefinement_subject_bound, byzantineEpistemicMesh_subject_bound, cartridgeRevocationCoherency_subject_bound, chatTurnPrefixAndWorkerLifecycle_subject_bound, coherentServingLeaseGovernor_subject_bound, coldBootAndMmapPrefill_subject_bound, counterfactualCausalRefutation_subject_bound, crossRepoProofCarryingCartridge_subject_bound, dispatchResidencyGovernor_subject_bound, emmuKvFabricSession_subject_bound, emmuStratifiedQuantCow_subject_bound, emmuStreamingFabricCodec_subject_bound, entropyFeedbackTelemetry_subject_bound, epistemicDecisionCollapse_subject_bound, epistemicFabricGovernor_subject_bound, epistemicGainCalibrationGovernor_subject_bound, epistemicSiliconSynthesis_subject_bound, epistemicStateAlgebra_subject_bound, eventLatchAndDispatch_subject_bound, executionResidencyGovernor_subject_bound, globalAtomicBoxCasRmw_subject_bound, globalAtomicFxboxAndLexicalCasRmw_subject_bound, globalAtomicSingletonReplaceAndOrdering_subject_bound, globalAtomicToctouAndOwnershipTake_subject_bound, globalSeqlockFenceSafety_subject_bound, graphDiffMorphism_subject_bound, hierarchicalLongHorizonResume_subject_bound, hybridComputeOffloadRouter_subject_bound, jointToolEffectHandoffRewind_subject_bound, lineagePoolCoherency_subject_bound, losslessGemvCegarPlanner_subject_bound, lowmemEnergyStillSlab_subject_bound, marginCertifiedDepthExit_subject_bound, pinSafeDeferredRetireCache_subject_bound, residencyBorrowHeadroom_subject_bound, resumableWiringAndHolographicMoe_subject_bound, reversibleEpistemicContinuation_subject_bound, selfEvolvingVerifier_subject_bound, semanticResidualTransport_subject_bound, seqlockConsistentAbPackstoreAtomicHydrate_subject_bound, servingAccelerationConvergence_subject_bound, shannonEntropyTreeGovernor_subject_bound, singleMachineMemoryFloorResidency_subject_bound, singleNodeLowmemEnergyEngine_subject_bound, sliceResidencyGovernor_subject_bound, sparseExpertResidency_subject_bound, stdEpistemicFrontier_subject_bound, stdEpistemicSyncGovernor_subject_bound, stdLeaseLedger_subject_bound, stdSyncChannelConvergence_subject_bound, stillArenaShmRing_subject_bound, turnQuiescentConfigGovernor_subject_bound, unifiedDecisionPackstoreEscalation_subject_bound, weightWiringAndAttentionCert_subject_bound]

theorem all_live_entries_admitted :
    allLiveEntries.all CodeBoundEntry.admitted = true := by
  simp [allLiveEntries, ascentFederatedLineageOracle_entry_admitted, bitemporalCausalIrAdversarial_entry_admitted, bitemporalFederatedLineage_entry_admitted, epistemicBpatUnifiedCoordinator_entry_admitted, epistemicCausalCutAdmission_entry_admitted, epistemicContextDrafter_entry_admitted, epistemicDeltaCompactionFocal_entry_admitted, epistemicDeltaSedimentHolo_entry_admitted, epistemicMemoryBeliefRevision_entry_admitted, epistemicMvccSexprInterlock_entry_admitted, epistemicScaleFreeClosure_entry_admitted, epistemicSedimentationGraphar_entry_admitted, lineageEvidenceCausalQuality_entry_admitted, longHorizonLineageCoordinator_entry_admitted, physicalGrapharWorklistDred_entry_admitted, protoAscentTcDynamicDsl_entry_admitted, reasoningEpistemicSync_entry_admitted, thinkRiskConformalSemiring_entry_admitted, globalAtomicCellZeroRawBox_entry_admitted, actorDirectForwardDispatch_entry_admitted, adaptiveSupervisedActor_entry_admitted, concurrencyPoolActorTeardown_entry_admitted, directReplyQuorumAndFence_entry_admitted, fiberContinuationActorExecutor_entry_admitted, lockfreeTopicAndAffinityDirectory_entry_admitted, microStreamBroker_entry_admitted, bankedGdnPoolAndSafeQuotient_entry_admitted, epistemicTraceJitGossip_entry_admitted, geometricWaveHorizon_entry_admitted, prewarmEgraphAutolock_entry_admitted, actorDataPlaneLifecycle_entry_admitted, emmuKvBranchStealTable_entry_admitted, emmuKvTierDiskStore_entry_admitted, emmuKvTierDramBank_entry_admitted, emmuSeqlockDirectoryAtomicHydrate_entry_admitted, lazyOverclockGovernance_entry_admitted, meshResidencyGovernor_entry_admitted, clusterRouterEppLifecycle_entry_admitted, clusterTrafficGovernanceSync_entry_admitted, globalPooSlotAtomicCell_entry_admitted, meshGatewaySyncLifecycle_entry_admitted, stateHandoffSyncAndSeal_entry_admitted, ascentMonotonicLongHorizonFixpoint_entry_admitted, breakerBirthAndSseFraming_entry_admitted, byteDfaBpeJumpRefinement_entry_admitted, byzantineEpistemicMesh_entry_admitted, cartridgeRevocationCoherency_entry_admitted, chatTurnPrefixAndWorkerLifecycle_entry_admitted, coherentServingLeaseGovernor_entry_admitted, coldBootAndMmapPrefill_entry_admitted, counterfactualCausalRefutation_entry_admitted, crossRepoProofCarryingCartridge_entry_admitted, dispatchResidencyGovernor_entry_admitted, emmuKvFabricSession_entry_admitted, emmuStratifiedQuantCow_entry_admitted, emmuStreamingFabricCodec_entry_admitted, entropyFeedbackTelemetry_entry_admitted, epistemicDecisionCollapse_entry_admitted, epistemicFabricGovernor_entry_admitted, epistemicGainCalibrationGovernor_entry_admitted, epistemicSiliconSynthesis_entry_admitted, epistemicStateAlgebra_entry_admitted, eventLatchAndDispatch_entry_admitted, executionResidencyGovernor_entry_admitted, globalAtomicBoxCasRmw_entry_admitted, globalAtomicFxboxAndLexicalCasRmw_entry_admitted, globalAtomicSingletonReplaceAndOrdering_entry_admitted, globalAtomicToctouAndOwnershipTake_entry_admitted, globalSeqlockFenceSafety_entry_admitted, graphDiffMorphism_entry_admitted, hierarchicalLongHorizonResume_entry_admitted, hybridComputeOffloadRouter_entry_admitted, jointToolEffectHandoffRewind_entry_admitted, lineagePoolCoherency_entry_admitted, losslessGemvCegarPlanner_entry_admitted, lowmemEnergyStillSlab_entry_admitted, marginCertifiedDepthExit_entry_admitted, pinSafeDeferredRetireCache_entry_admitted, residencyBorrowHeadroom_entry_admitted, resumableWiringAndHolographicMoe_entry_admitted, reversibleEpistemicContinuation_entry_admitted, selfEvolvingVerifier_entry_admitted, semanticResidualTransport_entry_admitted, seqlockConsistentAbPackstoreAtomicHydrate_entry_admitted, servingAccelerationConvergence_entry_admitted, shannonEntropyTreeGovernor_entry_admitted, singleMachineMemoryFloorResidency_entry_admitted, singleNodeLowmemEnergyEngine_entry_admitted, sliceResidencyGovernor_entry_admitted, sparseExpertResidency_entry_admitted, stdEpistemicFrontier_entry_admitted, stdEpistemicSyncGovernor_entry_admitted, stdLeaseLedger_entry_admitted, stdSyncChannelConvergence_entry_admitted, stillArenaShmRing_entry_admitted, turnQuiescentConfigGovernor_entry_admitted, unifiedDecisionPackstoreEscalation_entry_admitted, weightWiringAndAttentionCert_entry_admitted]

end Kontinuum.LiveRefutationReceipts
