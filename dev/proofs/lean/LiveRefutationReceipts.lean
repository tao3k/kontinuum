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
def_live_receipt turnQuiescentConfigGovernor "turn-quiescent-config-governor"
  sources: ["std/algorithms/turn-quiescent-config-governor.ss" @@ "ee4523264a97d61ff04ead19625174c3"]
  spec:    ("dev/proofs/quint/turn_quiescent_config_shadow_evolution_spec.qnt" @@ "240e471b45b56d14818e49aec1a360ed")
  oracle:  ("t/conformance/turn-quiescent-itf-conformance.ss" @@ "44634762b9c107c02b73b177cffa62d1")
  digest:  "11a6955f4352b63f02e0e6687725847f"
  probes:  [conformanceProbe "turn-quiescent-config-governor:itf-conformance", faultKillProbe "turn-quiescent-config-governor:non-vacuity-fault-kill"]

def_live_receipt bankedGdnPoolAndSafeQuotient "banked-gdn-pool-and-safe-quotient"
  sources: ["runtime/decode/banked-gdn-pool.ss" @@ "327cfda5efc475ad86b940aab50c48aa", "runtime/decode/canonical-quotient-verifier.ss" @@ "ea331a081220589e10445830e5d289b0"]
  spec:    ("dev/proofs/quint/shannon-entropy-bpat/banked_gdn_pool_and_safe_quotient_spec.qnt" @@ "e1ddc74716798dbba1ec4d40170fc038")
  oracle:  ("t/conformance/banked-gdn-quotient-itf-conformance.ss" @@ "64c738ff3a08a7df34d9f6810222de1b")
  digest:  "feba9d8fd856cfd0569b78d44d8c6c6a"
  probes:  [conformanceProbe "banked-gdn-pool-and-safe-quotient:itf-conformance", faultKillProbe "banked-gdn-pool-and-safe-quotient:non-vacuity-fault-kill", permutationKillProbe "canonical-quotient:sibling-order-invariance"]

def_live_receipt emmuKvBranchStealTable "emmu-kv-branch-steal-table"
  sources: ["runtime/emmu-kv/branch-steal-table.ss" @@ "d6ee25e613c6b412ed1a164ec3823eff"]
  spec:    ("dev/proofs/quint/emmu_kv_branch_steal_table_lifecycle_spec.qnt" @@ "ba6cadd1a1d1fea193e97b1285ff2e59")
  oracle:  ("t/conformance/branch-steal-itf-conformance.ss" @@ "48fd40ab63abb4cfaa914a551a9c52a5")
  digest:  "7a651b3267040b7141cf24c0827d7c79"
  probes:  [conformanceProbe "emmu-kv-branch-steal-table:itf-conformance", faultKillProbe "emmu-kv-branch-steal-table:non-vacuity-fault-kill"]

def_live_receipt emmuKvTierDramBank "emmu-kv-tier-dram-bank"
  sources: ["runtime/emmu-kv/tier-dram-bank.ss" @@ "38ad59a5ec5f170d4b15ec1597055a83", "std/lease/emmu-slab-arena.ss" @@ "630545a5b21a462064a04e23e4c78425", "std/lease/emmu-slab-storage.ss" @@ "489e1c2894753786b8e173590bd4579e"]
  spec:    ("dev/proofs/quint/emmu_kv_tier_dram_bank_offload_restore_spec.qnt" @@ "56bc516ad4d3885cacfb9bd065a5110b")
  oracle:  ("t/conformance/tier-dram-bank-itf-conformance.ss" @@ "7371d860fdabe5311ef5a4e4e04dca46")
  digest:  "ff66b9fdde81a682e7d90ec5efc253f7"
  probes:  [conformanceProbe "emmu-kv-tier-dram-bank:itf-conformance", faultKillProbe "emmu-kv-tier-dram-bank:non-vacuity-fault-kill", boundaryKillProbe "tier-dram-bank:unallocated-slab-fail-closed"]

def_live_receipt emmuKvTierDiskStore "emmu-kv-tier-disk-store"
  sources: ["runtime/emmu-kv/tier-disk-store.ss" @@ "0fd157889875644a061ce351bf389bba", "std/lease/emmu-slab-arena.ss" @@ "630545a5b21a462064a04e23e4c78425", "std/lease/emmu-slab-storage.ss" @@ "489e1c2894753786b8e173590bd4579e"]
  spec:    ("dev/proofs/quint/emmu_kv_tier_disk_store_persistence_spec.qnt" @@ "4452f96e1f457ef03413be429ec6324d")
  oracle:  ("t/conformance/tier-disk-store-itf-conformance.ss" @@ "2e98877cad01ed3640e7785e78f73990")
  digest:  "8ad56c58e317c1c6e014d260b886fa86"
  probes:  [conformanceProbe "emmu-kv-tier-disk-store:itf-conformance", faultKillProbe "emmu-kv-tier-disk-store:non-vacuity-fault-kill", faultKillProbe "tier-disk-store:inplace-corrupt-self-heal"]

def_live_receipt emmuKvFabricSession "emmu-kv-fabric-session"
  sources: ["std/lease/profile-bundle.ss" @@ "c6071c0e9b35206536a38f1eb92629bc", "runtime/emmu-kv/still-arena-ops.ss" @@ "68e0e8a4ce4d12537b86747c223ab5f3", "runtime/emmu-kv/container-lineage-ops.ss" @@ "cf98cee92f0b09bdbcefaff89981d70c", "runtime/emmu-kv/spec-memo-index.ss" @@ "7d6ce65f1038736c35618abe512f0141", "runtime/emmu-kv/epoch-continuation-ring.ss" @@ "e088dc134b23b1706266b083ce655948"]
  spec:    ("dev/proofs/quint/emmu_kv_fabric_session_spec.qnt" @@ "0aa7235f162710bcc8bd7e7d4246dba4")
  oracle:  ("t/conformance/fabric-session-itf-conformance.ss" @@ "3f8fbe5e0e49424c5c18f87336577150")
  digest:  "f0ee420fb3ed439bb469c8364e220bda"
  probes:  [conformanceProbe "emmu-kv-fabric-session:itf-conformance", faultKillProbe "emmu-kv-fabric-session:non-vacuity-fault-kill", concurrencyKillProbe "fabric-session:atomic-close-fence-barrier"]

def_live_receipt actorDataPlaneLifecycle "actor-data-plane-lifecycle"
  sources: ["runtime/emmu-kv/features/pd-slab-stage/stage.ss" @@ "2365d32c33f8ed3bcbd828267fe1d1d3", "runtime/concurrency/features/adaptive-actor-supervisor/supervisor.ss" @@ "5151aeba7e7e401c9b2b45a699ea4bf1"]
  spec:    ("dev/proofs/quint/actor_data_plane_lifecycle_spec.qnt" @@ "181e3fd2491edf48021e4b5c1a575250")
  oracle:  ("t/conformance/actor-data-plane-lifecycle-itf-conformance.ss" @@ "f52d1196c0f549c73e96fddaab2148f6")
  digest:  "adcfcfc624b372df1ac07f623a3214e3"
  probes:  [conformanceProbe "actor-data-plane-lifecycle:itf-conformance", faultKillProbe "actor-data-plane-lifecycle:non-vacuity-fault-kill", concurrencyKillProbe "pd-slab-stage:no-closed-ct-zombie-after-purge"]

def_live_receipt clusterRouterEppLifecycle "cluster-router-epp-lifecycle"
  sources: ["server/idwr-mesh/cluster-router-epp-state.ss" @@ "b264e6effbfd9f26c8cacc78883affb2", "server/idwr-mesh/cluster-router-epp-scoring.ss" @@ "af0c7a6c666a3ad270729de43c36ff80"]
  spec:    ("dev/proofs/quint/cluster_router_epp_sync_lifecycle_spec.qnt" @@ "f217d0c96ef6e2148f1d95efac6fa947")
  oracle:  ("t/conformance/cluster-router-epp-itf-conformance.ss" @@ "31bbccf6284b044e32f9919078e1a4e6")
  digest:  "a63cc239ee4a927b235cd31c786517a4"
  probes:  [conformanceProbe "cluster-router-epp-lifecycle:itf-conformance", faultKillProbe "cluster-router-epp-lifecycle:non-vacuity-fault-kill", concurrencyKillProbe "cluster-router-epp:cas-exact-once-start-stop-race", boundaryKillProbe "cluster-router-epp:owner-fifo-reinsert-and-bounded-compaction"]

def_live_receipt byzantineEpistemicMesh "byzantine-epistemic-mesh"
  sources: ["std/algorithms/byzantine-epistemic-mesh.ss" @@ "7966da0b8d1dc017786c627a32afcc3f"]
  spec:    ("dev/proofs/quint/byzantine_proof_carrying_epistemic_mesh_spec.qnt" @@ "42b44d1a8cf5f54d412313bef0215ee0")
  oracle:  ("t/conformance/byzantine-epistemic-mesh-itf-conformance.ss" @@ "4f8a6d6937837560da2a63a9ac9d94e9")
  digest:  "1e688e64c6a75cfe5281a348e77b13dc"
  probes:  [conformanceProbe "byzantine-epistemic-mesh:itf-conformance", faultKillProbe "byzantine-epistemic-mesh:non-vacuity-fault-kill", concurrencyKillProbe "byzantine-mesh:concurrent-revoke-vs-crdt-join-epoch-fence", boundaryKillProbe "byzantine-mesh:epoch-ceiling-saturation-and-pow2-guard"]

def_live_receipt lockfreeTopicAndAffinityDirectory "lockfree-topic-and-affinity-directory"
  sources: ["runtime/concurrency/topic-directory.ss" @@ "79a8dd23446c500fecdd9eedf0529d24"]
  spec:    ("dev/proofs/quint/lockfree_engine_index_and_topic_directory_spec.qnt" @@ "42b462886d7ed8f188b9d28323e3b2a9")
  oracle:  ("t/conformance/topic-directory-itf-conformance.ss" @@ "c2579f4fcbc5b82e9ed82715a99e426a")
  digest:  "4d9bbc67fe4a4b14104daec493de665a"
  probes:  [conformanceProbe "lockfree-topic-and-affinity-directory:itf-conformance", faultKillProbe "lockfree-topic-and-affinity-directory:non-vacuity-fault-kill", concurrencyKillProbe "topic-directory:concurrent-affinity-put-evict-epoch-fence", boundaryKillProbe "topic-directory:opaque-node-fanout-and-expert-bitmap-affinity"]

def_live_receipt clusterTrafficGovernanceSync "cluster-traffic-governance-sync"
  sources: ["server/idwr-mesh/cluster-traffic-governance-state.ss" @@ "dbaae8b58be2f0fd52d1df64974a602b"]
  spec:    ("dev/proofs/quint/cluster_traffic_governance_sync_spec.qnt" @@ "7549822f562184b5fc88c96fcf70123b")
  oracle:  ("t/conformance/cluster-traffic-governance-itf-conformance.ss" @@ "2d4fa6eacb67ce52b2c5b4ec497b83e2")
  digest:  "f701b8abed145dfacdeb4ff3b5cd260c"
  probes:  [conformanceProbe "cluster-traffic-governance-sync:itf-conformance", faultKillProbe "cluster-traffic-governance-sync:non-vacuity-fault-kill", boundaryKillProbe "cluster-traffic-governance:canary-weight-clamp-and-lossless-reclaim", concurrencyKillProbe "cluster-traffic-governance:concurrent-proto-clamp-vs-admit-and-snapshot"]

def_live_receipt epistemicDecisionCollapse "epistemic-decision-collapse"
  sources: ["std/algorithms/epistemic-decision-collapse.ss" @@ "3b7eacebb98980fba3c9b3b66f5a62a7"]
  spec:    ("dev/proofs/quint/epistemic_decision_collapse_spec.qnt" @@ "f3a0a469f09962408ff21820057fe879")
  oracle:  ("t/conformance/epistemic-decision-collapse-itf-conformance.ss" @@ "c4e8bd1ead19b0d305843dcbb3ecfc5c")
  digest:  "1c9c368758f7f0bc65025feb6782ef09"
  probes:  [conformanceProbe "epistemic-decision-collapse:itf-conformance", faultKillProbe "epistemic-decision-collapse:non-vacuity-fault-kill", concurrencyKillProbe "epistemic-decision-collapse:concurrent-commit-fact-change-vs-lookup-fast", boundaryKillProbe "epistemic-decision-collapse:pow2-guard-negative-winner-and-bit-epoch"]

def_live_receipt cartridgeRevocationCoherency "cartridge-revocation-coherency"
  sources: ["std/algorithms/proof-carrying-skill-cartridge.ss" @@ "4a80bb128112bb107a36c4ddb8dfa59a", "std/algorithms/epistemic-decision-collapse.ss" @@ "3b7eacebb98980fba3c9b3b66f5a62a7"]
  spec:    ("dev/proofs/quint/cartridge_revocation_coherency_spec.qnt" @@ "8d284d07cac86130954beb52b82a8561")
  oracle:  ("t/conformance/cartridge-revocation-coherency-itf-conformance.ss" @@ "95282c6993bbbf3111f6e444c0fe8584")
  digest:  "c35930c9965b922114438ae0d55d26f3"
  probes:  [conformanceProbe "cartridge-revocation-coherency:itf-conformance", faultKillProbe "cartridge-revocation-coherency:non-vacuity-fault-kill", concurrencyKillProbe "cartridge-revocation-coherency:concurrent-revoke-vs-seed-and-lookup", boundaryKillProbe "cartridge-revocation-coherency:negative-ns-reject-and-pow2-guard"]

def_live_receipt counterfactualCausalRefutation "counterfactual-causal-refutation"
  sources: ["std/algorithms/counterfactual-causal-refutation.ss" @@ "7acbfb64afa72fdbbda8e5417743aa87"]
  spec:    ("dev/proofs/quint/counterfactual_causal_refutation_spec.qnt" @@ "7fb50402e895a40409357f1b4aaaa248")
  oracle:  ("t/conformance/counterfactual-causal-refutation-itf-conformance.ss" @@ "86c3417fad0963ee29a6ec91ac72a144")
  digest:  "affe807dff52ca1127ddb40a2c7926db"
  probes:  [conformanceProbe "counterfactual-causal-refutation:itf-conformance", faultKillProbe "counterfactual-causal-refutation:non-vacuity-fault-kill", concurrencyKillProbe "counterfactual-causal-refutation:concurrent-seqlock-safe-and-gate-stress", boundaryKillProbe "counterfactual-causal-refutation:cost-dominance-clamp-and-censorship-defense"]

def_live_receipt stateHandoffSyncAndSeal "state-handoff-sync-and-seal"
  sources: ["server/idwr-mesh/state-handoff-state.ss" @@ "304a9b31cfaebec765ccd07396fd5735", "server/idwr-mesh/state-handoff-routes.ss" @@ "ec052ac7bb54ffa7cb62891f4ac96b5b", "server/idwr-mesh/state-handoff-codec.ss" @@ "0e930b073f789fc2f5debec7cb247601"]
  spec:    ("dev/proofs/quint/state_handoff_sync_seal_spec.qnt" @@ "0b977af0628593c877c5f2d323f966e4")
  oracle:  ("t/conformance/state-handoff-sync-seal-itf-conformance.ss" @@ "42202c1de7087a5cdb06e770f9ffbb6c")
  digest:  "6641073a064837a62d05db787b07b6ee"
  probes:  [conformanceProbe "state-handoff-sync-and-seal:itf-conformance", faultKillProbe "state-handoff-sync-and-seal:non-vacuity-fault-kill", concurrencyKillProbe "state-handoff:concurrent-import-evict-and-telemetry-stress", boundaryKillProbe "state-handoff:negative-tenant-aba-fifo-and-cap-shrink"]

def_live_receipt epistemicTraceJitGossip "epistemic-trace-jit-gossip"
  sources: ["runtime/decode/epistemic-trace-jit.ss" @@ "0b7de3cfda7576722bc43d267f620d67"]
  spec:    ("dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit.qnt" @@ "df9504c32601436bd54d2ade8cc45da9")
  oracle:  ("t/conformance/epistemic-trace-jit-gossip-itf-conformance.ss" @@ "bdb2d001d1dbb957f9880d54d8cd03f2")
  digest:  "cb86d6e1c437b96f386f2c3d2736d45b"
  probes:  [conformanceProbe "epistemic-trace-jit-gossip:itf-conformance", faultKillProbe "epistemic-trace-jit-gossip:non-vacuity-fault-kill", boundaryKillProbe "epistemic-trace-jit:byzantine-downgrade-shield-window-and-empty-anchor", faultKillProbe "epistemic-trace-jit:wire-tamper-cross-model-oversize-and-quotient-idempotence"]

def_live_receipt prewarmEgraphAutolock "prewarm-egraph-autolock"
  sources: ["runtime/decode/prewarm-egraph-autolock.ss" @@ "fbce7810620ba793bcaf777636514a34"]
  spec:    ("dev/proofs/quint/persistent-cps-mimo-trace-jit/prewarm_egraph_autolock.qnt" @@ "a77558c2099fcf31a6bc340637e90c4a")
  oracle:  ("t/conformance/prewarm-egraph-autolock-itf-conformance.ss" @@ "f736f7f2f09f4cb76afcb29432e154a5")
  digest:  "885817a12c850c37d71768fe44c30bba"
  probes:  [conformanceProbe "prewarm-egraph-autolock:itf-conformance", faultKillProbe "prewarm-egraph-autolock:non-vacuity-fault-kill", boundaryKillProbe "prewarm-egraph-autolock:occupancy-overflow-sram-ceiling-and-dedup", faultKillProbe "prewarm-egraph-autolock:zero-ulp-rewrite-rejection-and-hardware-envelope"]

def_live_receipt geometricWaveHorizon "geometric-wave-horizon"
  sources: ["runtime/decode/geometric-wave-horizon.ss" @@ "008479654eaff83962521c7cdb789975", "runtime/decode/epistemic-wave-governor.ss" @@ "dc68e654f60d6cef2da149b87223658a"]
  spec:    ("dev/proofs/quint/geometric_wave_horizon_spec.qnt" @@ "07111a10d6b9c53677d395407b74809e")
  oracle:  ("t/conformance/geometric-wave-horizon-itf-conformance.ss" @@ "ee9b2cc1b32a72510f520915fa6ac785")
  digest:  "a09283da1d824add9d9ae79d15630ef6"
  probes:  [conformanceProbe "geometric-wave-horizon:itf-conformance", faultKillProbe "geometric-wave-horizon:non-vacuity-fault-kill", boundaryKillProbe "geometric-wave-horizon:boundary-occupancy-and-governor-math", concurrencyKillProbe "geometric-wave-horizon:concurrent-prewarm-stats-and-shape-memo-poisoning"]

def_live_receipt directReplyQuorumAndFence "direct-reply-quorum-and-fence"
  sources: ["runtime/concurrency/race-coordinator.ss" @@ "fbc1c79b750803e666890863f0b6c0fb"]
  spec:    ("dev/proofs/quint/actor-race-quorum-stream/direct_reply_quorum_and_fence_spec.qnt" @@ "a857965c9ecbedc98b4072412a3923b9")
  oracle:  ("t/conformance/direct-reply-quorum-and-fence-itf-conformance.ss" @@ "a3c8ec59478c0544079d368cde6ec560")
  digest:  "d93c91c32542df6ba3142c523f4c140c"
  probes:  [conformanceProbe "direct-reply-quorum-and-fence:itf-conformance", faultKillProbe "direct-reply-quorum-and-fence:non-vacuity-fault-kill", concurrencyKillProbe "direct-reply-quorum-and-fence:concurrent-race-calm-and-fence-stress", boundaryKillProbe "direct-reply-quorum-and-fence:oob-overflow-and-monotone-quorum"]

def_live_receipt microStreamBroker "micro-stream-broker"
  sources: ["runtime/concurrency/micro-stream.ss" @@ "6159e720bafc0838200a0bb33468aa2a"]
  spec:    ("dev/proofs/quint/actor-race-quorum-stream/micro_stream_broker_spec.qnt" @@ "f95e5a534868f51a3552ea00a846e721")
  oracle:  ("t/conformance/micro-stream-broker-itf-conformance.ss" @@ "bfaa355b3b352b1c4685c8c8afe20eda")
  digest:  "6ce9bb8c2fa2793348d4709f61bdf67d"
  probes:  [conformanceProbe "micro-stream-broker:itf-conformance", faultKillProbe "micro-stream-broker:non-vacuity-fault-kill", concurrencyKillProbe "micro-stream-broker:concurrent-dekker-wake-piggyback-and-nonneg-pending", boundaryKillProbe "micro-stream-broker:fair-alternation-and-atomic-receipt-fail-closed"]

def_live_receipt lineagePoolCoherency "lineage-pool-coherency"
  sources: ["std/algorithms/lineage-pool-core.ss" @@ "2c6d2e8ebe56e465f63c21cf88456768", "std/algorithms/lineage-pool.ss" @@ "bfa76e336eedaaa3fcb5d09a0f4249a3", "std/algorithms/lineage-pool-session.ss" @@ "aa9a1750a10346129e49d00dafdb122d"]
  spec:    ("dev/proofs/quint/lineage_pool_coherency_spec.qnt" @@ "14baec3d4ff3c073ffbb9d77f752acb4")
  oracle:  ("t/conformance/lineage-pool-coherency-itf-conformance.ss" @@ "c49b3d6c63974051d39463ef392e2e50")
  digest:  "67c40952eed3f07ab9289351cf0ee1a0"
  probes:  [conformanceProbe "lineage-pool-coherency:itf-conformance", faultKillProbe "lineage-pool-coherency:non-vacuity-fault-kill", concurrencyKillProbe "lineage-pool-coherency:concurrent-seqlock-append-and-transitive-quarantine", boundaryKillProbe "lineage-pool-coherency:transitive-quarantine-evict-and-session-cleanup"]

def_live_receipt reasoningEpistemicSync "reasoning-epistemic-sync"
  sources: ["reasoning/evolution/reasoning-sync-governor.ss" @@ "a1307368941c72209f9cc92d67fd9f6e", "reasoning/evolution/wave-window-meter.ss" @@ "d06a3edbe9a5fd17b5b9b94b29f29654", "reasoning/evolution/self-evolution-loop.ss" @@ "dbf06a60a5d52d88314f05095f7a6ff4"]
  spec:    ("dev/proofs/quint/reasoning_epistemic_sync_spec.qnt" @@ "e293efeebdd19517a97de45a3ce959ab")
  oracle:  ("t/conformance/reasoning-epistemic-sync-itf-conformance.ss" @@ "86413465230d0d0c5570fe3a17de22b2")
  digest:  "ac1e25f2ba6b9ea5f24dc8a977e329ea"
  probes:  [conformanceProbe "reasoning-epistemic-sync:itf-conformance", faultKillProbe "reasoning-epistemic-sync:non-vacuity-fault-kill", concurrencyKillProbe "reasoning-epistemic-sync:concurrent-daemon-drain-and-wave-meter", boundaryKillProbe "reasoning-epistemic-sync:fail-closed-gates-and-peer-reserve"]

def_live_receipt lazyOverclockGovernance "lazy-overclock-governance"
  sources: ["runtime/emmu-kv/lazy-overclock.ss" @@ "b6b4bff84de499a3549e7d9208061bc1"]
  spec:    ("dev/proofs/quint/lazy_overclock_governance_and_short_circuit_serving_spec.qnt" @@ "213c61c5ec40d02762f1b229bbb56f38")
  oracle:  ("t/conformance/lazy-overclock-governance-itf-conformance.ss" @@ "efdaabc0e3f73073f60554c6f5080262")
  digest:  "230ee25d7f0f27d089bb6420b0a88ace"
  probes:  [conformanceProbe "lazy-overclock-governance:itf-conformance", faultKillProbe "lazy-overclock-governance:non-vacuity-fault-kill", concurrencyKillProbe "lazy-overclock-governance:concurrent-pin-shed-drain-and-destroy-freeze", boundaryKillProbe "lazy-overclock-governance:pinned-slab-floor-warm-export-and-overflow-guard"]

def_live_receipt actorDirectForwardDispatch "actor-direct-forward-dispatch"
  sources: ["runtime/concurrency/features/actor-dispatch-pool/pool.ss" @@ "c373cf6c8dec185b4140d8775bddfa21"]
  spec:    ("dev/proofs/quint/actor_direct_forward_dispatch_spec.qnt" @@ "c615126f4e394de83a043887adc6c306")
  oracle:  ("t/conformance/actor-direct-forward-dispatch-itf-conformance.ss" @@ "1bd264b786316e68b777b20db5282068")
  digest:  "384e29fa9b043917582e3f0bceff6f3f"
  probes:  [conformanceProbe "actor-direct-forward-dispatch:itf-conformance", faultKillProbe "actor-direct-forward-dispatch:non-vacuity-fault-kill", boundaryKillProbe "actor-direct-forward-dispatch:adaptive-sizing-drain-before-stop-and-seqno-cas", concurrencyKillProbe "actor-direct-forward-dispatch:concurrent-admit-vs-drain-close-and-dup-cas-storm"]

def_live_receipt adaptiveSupervisedActor "adaptive-supervised-actor"
  sources: ["runtime/concurrency/features/adaptive-actor-plan/plan.ss" @@ "228af714048e39b9f59914f7cc11a59e", "runtime/concurrency/features/adaptive-actor-supervisor/actor-types.ss" @@ "153d8be1b807e9adfbb544265795cf1a", "runtime/concurrency/features/adaptive-actor-supervisor/supervisor.ss" @@ "5151aeba7e7e401c9b2b45a699ea4bf1", "runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime.ss" @@ "24da5faa4a89b63febd93939dd306f96"]
  spec:    ("dev/proofs/quint/adaptive_supervised_actor_spec.qnt" @@ "264f32d6bb43714c22dc2d94ca56f381")
  oracle:  ("t/conformance/adaptive-supervised-actor-itf-conformance.ss" @@ "16fbe9f97e0e81d356db3a8777e917b5")
  digest:  "01ad7a6b8b12a6c970fce768eb9ae01e"
  probes:  [conformanceProbe "adaptive-supervised-actor:itf-conformance", faultKillProbe "adaptive-supervised-actor:non-vacuity-fault-kill", concurrencyKillProbe "adaptive-supervised-actor:concurrent-cas-rescale-monotonic-gen-and-credit-conservation", boundaryKillProbe "adaptive-supervised-actor:sizing-antitonicity-restart-escalation-and-burst-actor"]

def_live_receipt emmuSeqlockDirectoryAtomicHydrate "emmu-seqlock-directory-atomic-hydrate"
  sources: ["runtime/emmu-kv/gambit-emmu-slab.ss" @@ "0a1c4b1bdb7930bbe7e48f4216e432c7", "runtime/emmu-kv/short-circuit-mmu.ss" @@ "438de278ec343125a037ed770bab90ae"]
  spec:    ("dev/proofs/quint/emmu_seqlock_directory_atomic_hydrate_spec.qnt" @@ "6c371a905c2d856a0be2e87fa14b40dc")
  oracle:  ("t/conformance/emmu-seqlock-directory-atomic-hydrate-itf-conformance.ss" @@ "7dc8bfd03d795fa29e1fabf787e6d308")
  digest:  "c8f589d15fbbf841a7bfecffd2b0efb3"
  probes:  [conformanceProbe "emmu-seqlock-directory-atomic-hydrate:itf-conformance", faultKillProbe "emmu-seqlock-directory-atomic-hydrate:non-vacuity-fault-kill", concurrencyKillProbe "emmu-seqlock-directory:concurrent-seqlock-readers-vs-install-revoke-and-hydrate", boundaryKillProbe "emmu-seqlock-directory:knuth-backward-shift-exact-once-grad-and-boot-barrier"]

def_live_receipt meshResidencyGovernor "mesh-residency-governor"
  sources: ["runtime/residency/mesh-residency-governor.ss" @@ "f33a4b718621bf2aac2564cc3de7f7ad"]
  spec:    ("dev/proofs/quint/mesh_residency_governor_spec.qnt" @@ "8fd6196dafe6694837ac8c822594d568")
  oracle:  ("t/conformance/mesh-residency-governor-itf-conformance.ss" @@ "09f36601d90d499a53df18d73d14fc7a")
  digest:  "f3cdb7ed842d3cfa8e88b84a8ee792c0"
  probes:  [conformanceProbe "mesh-residency-governor:itf-conformance", faultKillProbe "mesh-residency-governor:non-vacuity-fault-kill", boundaryKillProbe "mesh-residency-governor:antitone-branch-lease-open-and-clamp-bounds", concurrencyKillProbe "mesh-residency-governor:concurrent-eager-poo-telemetry-and-reset"]

def_live_receipt meshGatewaySyncLifecycle "mesh-gateway-sync-lifecycle"
  sources: ["server/idwr-mesh/mesh-gateway-state.ss" @@ "43e24923f44c44fa4902b37fa30737f0", "server/idwr-mesh/mesh-gateway-codec.ss" @@ "9a1876fe6407563c175c306f7d520df1"]
  spec:    ("dev/proofs/quint/mesh_gateway_sync_lifecycle_spec.qnt" @@ "fc5fd8333a0e3d2f1e03db0f40a59d30")
  oracle:  ("t/conformance/mesh-gateway-sync-lifecycle-itf-conformance.ss" @@ "7e0cfb81469c0dd49f02fd0f53dba9a2")
  digest:  "68ac9045d8dff3693caf240028964651"
  probes:  [conformanceProbe "mesh-gateway-sync-lifecycle:itf-conformance", faultKillProbe "mesh-gateway-sync-lifecycle:non-vacuity-fault-kill", boundaryKillProbe "mesh-gateway-sync-lifecycle:codec-validation-dynamic-config-sync-and-unwind", concurrencyKillProbe "mesh-gateway-sync-lifecycle:concurrent-cas-lifecycle-conns-and-stats-storm"]

def_live_receipt sliceResidencyGovernor "slice-residency-governor"
  sources: ["std/lease/slice-residency-governor.ss" @@ "eda073eac710a615fdf829f33e8f5b72"]
  spec:    ("dev/proofs/quint/slice_residency_governor_spec.qnt" @@ "2354605c8110fa6e81576cf125b2bac7")
  oracle:  ("t/conformance/slice-residency-governor-itf-conformance.ss" @@ "e80221e2f04cec2eda1576694e272330")
  digest:  "f580d1f8bebf410d2aa6fb956b20de4b"
  probes:  [conformanceProbe "slice-residency-governor:itf-conformance", faultKillProbe "slice-residency-governor:non-vacuity-fault-kill", concurrencyKillProbe "slice-residency-governor:concurrent-telemetry-and-horizon-probe-swap", boundaryKillProbe "slice-residency-governor:footprint-guard-mode-lattice-and-caps"]

def_live_receipt dispatchResidencyGovernor "dispatch-residency-governor"
  sources: ["std/lease/dispatch-residency-governor.ss" @@ "07a7032e67f1c5097a139c5143a7eac3"]
  spec:    ("dev/proofs/quint/dispatch_residency_governor_spec.qnt" @@ "aca9c648a0716701c5a11b080e3857ff")
  oracle:  ("t/conformance/dispatch-residency-governor-itf-conformance.ss" @@ "8f4a7da62408a69c8bfc5328effa5902")
  digest:  "c1e15bf4d62382a12417ac32c4526cab"
  probes:  [conformanceProbe "dispatch-residency-governor:itf-conformance", faultKillProbe "dispatch-residency-governor:non-vacuity-fault-kill", concurrencyKillProbe "dispatch-residency-governor:concurrent-eager-poo-telemetry-and-policy-derive", boundaryKillProbe "dispatch-residency-governor:mode-lattice-antitone-caps-and-ttl-clamp"]


def allLiveSubjects : List CodeSubject :=
  [ turnQuiescentConfigGovernorSubject, bankedGdnPoolAndSafeQuotientSubject, emmuKvBranchStealTableSubject, emmuKvTierDramBankSubject, emmuKvTierDiskStoreSubject, emmuKvFabricSessionSubject, actorDataPlaneLifecycleSubject, clusterRouterEppLifecycleSubject, byzantineEpistemicMeshSubject, lockfreeTopicAndAffinityDirectorySubject, clusterTrafficGovernanceSyncSubject, epistemicDecisionCollapseSubject, cartridgeRevocationCoherencySubject, counterfactualCausalRefutationSubject, stateHandoffSyncAndSealSubject, epistemicTraceJitGossipSubject, prewarmEgraphAutolockSubject, geometricWaveHorizonSubject, directReplyQuorumAndFenceSubject, microStreamBrokerSubject, lineagePoolCoherencySubject, reasoningEpistemicSyncSubject, lazyOverclockGovernanceSubject, actorDirectForwardDispatchSubject, adaptiveSupervisedActorSubject, emmuSeqlockDirectoryAtomicHydrateSubject, meshResidencyGovernorSubject, meshGatewaySyncLifecycleSubject, sliceResidencyGovernorSubject, dispatchResidencyGovernorSubject ]

def allLiveEntries : List CodeBoundEntry :=
  [ turnQuiescentConfigGovernorEntry, bankedGdnPoolAndSafeQuotientEntry, emmuKvBranchStealTableEntry, emmuKvTierDramBankEntry, emmuKvTierDiskStoreEntry, emmuKvFabricSessionEntry, actorDataPlaneLifecycleEntry, clusterRouterEppLifecycleEntry, byzantineEpistemicMeshEntry, lockfreeTopicAndAffinityDirectoryEntry, clusterTrafficGovernanceSyncEntry, epistemicDecisionCollapseEntry, cartridgeRevocationCoherencyEntry, counterfactualCausalRefutationEntry, stateHandoffSyncAndSealEntry, epistemicTraceJitGossipEntry, prewarmEgraphAutolockEntry, geometricWaveHorizonEntry, directReplyQuorumAndFenceEntry, microStreamBrokerEntry, lineagePoolCoherencyEntry, reasoningEpistemicSyncEntry, lazyOverclockGovernanceEntry, actorDirectForwardDispatchEntry, adaptiveSupervisedActorEntry, emmuSeqlockDirectoryAtomicHydrateEntry, meshResidencyGovernorEntry, meshGatewaySyncLifecycleEntry, sliceResidencyGovernorEntry, dispatchResidencyGovernorEntry ]

theorem all_live_subjects_bound :
    allLiveSubjects.all CodeSubject.boundToRealCode = true := by
  simp [allLiveSubjects, turnQuiescentConfigGovernor_subject_bound, bankedGdnPoolAndSafeQuotient_subject_bound, emmuKvBranchStealTable_subject_bound, emmuKvTierDramBank_subject_bound, emmuKvTierDiskStore_subject_bound, emmuKvFabricSession_subject_bound, actorDataPlaneLifecycle_subject_bound, clusterRouterEppLifecycle_subject_bound, byzantineEpistemicMesh_subject_bound, lockfreeTopicAndAffinityDirectory_subject_bound, clusterTrafficGovernanceSync_subject_bound, epistemicDecisionCollapse_subject_bound, cartridgeRevocationCoherency_subject_bound, counterfactualCausalRefutation_subject_bound, stateHandoffSyncAndSeal_subject_bound, epistemicTraceJitGossip_subject_bound, prewarmEgraphAutolock_subject_bound, geometricWaveHorizon_subject_bound, directReplyQuorumAndFence_subject_bound, microStreamBroker_subject_bound, lineagePoolCoherency_subject_bound, reasoningEpistemicSync_subject_bound, lazyOverclockGovernance_subject_bound, actorDirectForwardDispatch_subject_bound, adaptiveSupervisedActor_subject_bound, emmuSeqlockDirectoryAtomicHydrate_subject_bound, meshResidencyGovernor_subject_bound, meshGatewaySyncLifecycle_subject_bound, sliceResidencyGovernor_subject_bound, dispatchResidencyGovernor_subject_bound]

theorem all_live_entries_admitted :
    allLiveEntries.all CodeBoundEntry.admitted = true := by
  simp [allLiveEntries, turnQuiescentConfigGovernor_entry_admitted, bankedGdnPoolAndSafeQuotient_entry_admitted, emmuKvBranchStealTable_entry_admitted, emmuKvTierDramBank_entry_admitted, emmuKvTierDiskStore_entry_admitted, emmuKvFabricSession_entry_admitted, actorDataPlaneLifecycle_entry_admitted, clusterRouterEppLifecycle_entry_admitted, byzantineEpistemicMesh_entry_admitted, lockfreeTopicAndAffinityDirectory_entry_admitted, clusterTrafficGovernanceSync_entry_admitted, epistemicDecisionCollapse_entry_admitted, cartridgeRevocationCoherency_entry_admitted, counterfactualCausalRefutation_entry_admitted, stateHandoffSyncAndSeal_entry_admitted, epistemicTraceJitGossip_entry_admitted, prewarmEgraphAutolock_entry_admitted, geometricWaveHorizon_entry_admitted, directReplyQuorumAndFence_entry_admitted, microStreamBroker_entry_admitted, lineagePoolCoherency_entry_admitted, reasoningEpistemicSync_entry_admitted, lazyOverclockGovernance_entry_admitted, actorDirectForwardDispatch_entry_admitted, adaptiveSupervisedActor_entry_admitted, emmuSeqlockDirectoryAtomicHydrate_entry_admitted, meshResidencyGovernor_entry_admitted, meshGatewaySyncLifecycle_entry_admitted, sliceResidencyGovernor_entry_admitted, dispatchResidencyGovernor_entry_admitted]

end Kontinuum.LiveRefutationReceipts
