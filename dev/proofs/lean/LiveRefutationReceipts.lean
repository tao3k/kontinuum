-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Machine-generated live real-code refutation receipts.
-- Regenerate via `leanpoo-quint --refute-suite ... --emit-receipts ...`.

import LeanPoo.Functional.EmpiricalRefutation
import LeanPoo.Object.CodeBoundModule
import LeanPoo.Object.CodeContractSyntax

namespace Kontinuum.LiveRefutationReceipts

open LeanPoo.Functional.EmpiricalRefutation
open LeanPoo.Object
open LeanPoo.Object.CodeContractSyntax
def turnQuiescentConfigGovernorSubject : CodeSubject := code_subject "turn-quiescent-config-governor"
  sources: ["std/algorithms/turn-quiescent-config-governor.ss" @@ "ee4523264a97d61ff04ead19625174c3"]
  spec:    ("dev/proofs/quint/turn_quiescent_config_shadow_evolution_spec.qnt" @@ "240e471b45b56d14818e49aec1a360ed")
  oracle:  ("t/conformance/turn-quiescent-itf-conformance.ss" @@ "44634762b9c107c02b73b177cffa62d1")
def turnQuiescentConfigGovernorDigest : String := "11a6955f4352b63f02e0e6687725847f"
def turnQuiescentConfigGovernorProbes : List AdversarialProbe := [conformanceProbe "turn-quiescent-config-governor:itf-conformance", faultKillProbe "turn-quiescent-config-governor:non-vacuity-fault-kill"]
def turnQuiescentConfigGovernorReceipt : RefutationReceipt := { subject := turnQuiescentConfigGovernorSubject, targetDigest := turnQuiescentConfigGovernorDigest, observations := turnQuiescentConfigGovernorProbes.map (fun p => observedPass p turnQuiescentConfigGovernorDigest) }
def turnQuiescentConfigGovernorEntry : CodeBoundEntry := { layerName := "turn-quiescent-config-governor", subject := turnQuiescentConfigGovernorSubject, probes := turnQuiescentConfigGovernorProbes, digest := turnQuiescentConfigGovernorDigest, receipt := turnQuiescentConfigGovernorReceipt }
theorem turnQuiescentConfigGovernor_entry_admitted : turnQuiescentConfigGovernorEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "turn-quiescent-config-governor" ["CodeBoundRoot"] turnQuiescentConfigGovernorSubject turnQuiescentConfigGovernorProbes turnQuiescentConfigGovernorDigest [] (by decide) (by decide) (by decide) (by decide)
theorem turnQuiescentConfigGovernor_receipt_admitted : turnQuiescentConfigGovernorReceipt.admitted turnQuiescentConfigGovernorSubject turnQuiescentConfigGovernorDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted turnQuiescentConfigGovernorEntry turnQuiescentConfigGovernor_entry_admitted
theorem turnQuiescentConfigGovernor_subject_bound : turnQuiescentConfigGovernorSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound turnQuiescentConfigGovernorEntry turnQuiescentConfigGovernor_entry_admitted

def bankedGdnPoolAndSafeQuotientSubject : CodeSubject := code_subject "banked-gdn-pool-and-safe-quotient"
  sources: ["runtime/decode/banked-gdn-pool.ss" @@ "327cfda5efc475ad86b940aab50c48aa", "runtime/decode/canonical-quotient-verifier.ss" @@ "ea331a081220589e10445830e5d289b0"]
  spec:    ("dev/proofs/quint/shannon-entropy-bpat/banked_gdn_pool_and_safe_quotient_spec.qnt" @@ "e1ddc74716798dbba1ec4d40170fc038")
  oracle:  ("t/conformance/banked-gdn-quotient-itf-conformance.ss" @@ "64c738ff3a08a7df34d9f6810222de1b")
def bankedGdnPoolAndSafeQuotientDigest : String := "feba9d8fd856cfd0569b78d44d8c6c6a"
def bankedGdnPoolAndSafeQuotientProbes : List AdversarialProbe := [conformanceProbe "banked-gdn-pool-and-safe-quotient:itf-conformance", faultKillProbe "banked-gdn-pool-and-safe-quotient:non-vacuity-fault-kill", permutationKillProbe "canonical-quotient:sibling-order-invariance"]
def bankedGdnPoolAndSafeQuotientReceipt : RefutationReceipt := { subject := bankedGdnPoolAndSafeQuotientSubject, targetDigest := bankedGdnPoolAndSafeQuotientDigest, observations := bankedGdnPoolAndSafeQuotientProbes.map (fun p => observedPass p bankedGdnPoolAndSafeQuotientDigest) }
def bankedGdnPoolAndSafeQuotientEntry : CodeBoundEntry := { layerName := "banked-gdn-pool-and-safe-quotient", subject := bankedGdnPoolAndSafeQuotientSubject, probes := bankedGdnPoolAndSafeQuotientProbes, digest := bankedGdnPoolAndSafeQuotientDigest, receipt := bankedGdnPoolAndSafeQuotientReceipt }
theorem bankedGdnPoolAndSafeQuotient_entry_admitted : bankedGdnPoolAndSafeQuotientEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "banked-gdn-pool-and-safe-quotient" ["CodeBoundRoot"] bankedGdnPoolAndSafeQuotientSubject bankedGdnPoolAndSafeQuotientProbes bankedGdnPoolAndSafeQuotientDigest [] (by decide) (by decide) (by decide) (by decide)
theorem bankedGdnPoolAndSafeQuotient_receipt_admitted : bankedGdnPoolAndSafeQuotientReceipt.admitted bankedGdnPoolAndSafeQuotientSubject bankedGdnPoolAndSafeQuotientDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted bankedGdnPoolAndSafeQuotientEntry bankedGdnPoolAndSafeQuotient_entry_admitted
theorem bankedGdnPoolAndSafeQuotient_subject_bound : bankedGdnPoolAndSafeQuotientSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound bankedGdnPoolAndSafeQuotientEntry bankedGdnPoolAndSafeQuotient_entry_admitted

def emmuKvBranchStealTableSubject : CodeSubject := code_subject "emmu-kv-branch-steal-table"
  sources: ["runtime/emmu-kv/branch-steal-table.ss" @@ "d6ee25e613c6b412ed1a164ec3823eff"]
  spec:    ("dev/proofs/quint/emmu_kv_branch_steal_table_lifecycle_spec.qnt" @@ "ba6cadd1a1d1fea193e97b1285ff2e59")
  oracle:  ("t/conformance/branch-steal-itf-conformance.ss" @@ "48fd40ab63abb4cfaa914a551a9c52a5")
def emmuKvBranchStealTableDigest : String := "7a651b3267040b7141cf24c0827d7c79"
def emmuKvBranchStealTableProbes : List AdversarialProbe := [conformanceProbe "emmu-kv-branch-steal-table:itf-conformance", faultKillProbe "emmu-kv-branch-steal-table:non-vacuity-fault-kill"]
def emmuKvBranchStealTableReceipt : RefutationReceipt := { subject := emmuKvBranchStealTableSubject, targetDigest := emmuKvBranchStealTableDigest, observations := emmuKvBranchStealTableProbes.map (fun p => observedPass p emmuKvBranchStealTableDigest) }
def emmuKvBranchStealTableEntry : CodeBoundEntry := { layerName := "emmu-kv-branch-steal-table", subject := emmuKvBranchStealTableSubject, probes := emmuKvBranchStealTableProbes, digest := emmuKvBranchStealTableDigest, receipt := emmuKvBranchStealTableReceipt }
theorem emmuKvBranchStealTable_entry_admitted : emmuKvBranchStealTableEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "emmu-kv-branch-steal-table" ["CodeBoundRoot"] emmuKvBranchStealTableSubject emmuKvBranchStealTableProbes emmuKvBranchStealTableDigest [] (by decide) (by decide) (by decide) (by decide)
theorem emmuKvBranchStealTable_receipt_admitted : emmuKvBranchStealTableReceipt.admitted emmuKvBranchStealTableSubject emmuKvBranchStealTableDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted emmuKvBranchStealTableEntry emmuKvBranchStealTable_entry_admitted
theorem emmuKvBranchStealTable_subject_bound : emmuKvBranchStealTableSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound emmuKvBranchStealTableEntry emmuKvBranchStealTable_entry_admitted

def emmuKvTierDramBankSubject : CodeSubject := code_subject "emmu-kv-tier-dram-bank"
  sources: ["runtime/emmu-kv/tier-dram-bank.ss" @@ "38ad59a5ec5f170d4b15ec1597055a83", "std/lease/emmu-slab-arena.ss" @@ "630545a5b21a462064a04e23e4c78425", "std/lease/emmu-slab-storage.ss" @@ "489e1c2894753786b8e173590bd4579e"]
  spec:    ("dev/proofs/quint/emmu_kv_tier_dram_bank_offload_restore_spec.qnt" @@ "56bc516ad4d3885cacfb9bd065a5110b")
  oracle:  ("t/conformance/tier-dram-bank-itf-conformance.ss" @@ "7371d860fdabe5311ef5a4e4e04dca46")
def emmuKvTierDramBankDigest : String := "ff66b9fdde81a682e7d90ec5efc253f7"
def emmuKvTierDramBankProbes : List AdversarialProbe := [conformanceProbe "emmu-kv-tier-dram-bank:itf-conformance", faultKillProbe "emmu-kv-tier-dram-bank:non-vacuity-fault-kill", boundaryKillProbe "tier-dram-bank:unallocated-slab-fail-closed"]
def emmuKvTierDramBankReceipt : RefutationReceipt := { subject := emmuKvTierDramBankSubject, targetDigest := emmuKvTierDramBankDigest, observations := emmuKvTierDramBankProbes.map (fun p => observedPass p emmuKvTierDramBankDigest) }
def emmuKvTierDramBankEntry : CodeBoundEntry := { layerName := "emmu-kv-tier-dram-bank", subject := emmuKvTierDramBankSubject, probes := emmuKvTierDramBankProbes, digest := emmuKvTierDramBankDigest, receipt := emmuKvTierDramBankReceipt }
theorem emmuKvTierDramBank_entry_admitted : emmuKvTierDramBankEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "emmu-kv-tier-dram-bank" ["CodeBoundRoot"] emmuKvTierDramBankSubject emmuKvTierDramBankProbes emmuKvTierDramBankDigest [] (by decide) (by decide) (by decide) (by decide)
theorem emmuKvTierDramBank_receipt_admitted : emmuKvTierDramBankReceipt.admitted emmuKvTierDramBankSubject emmuKvTierDramBankDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted emmuKvTierDramBankEntry emmuKvTierDramBank_entry_admitted
theorem emmuKvTierDramBank_subject_bound : emmuKvTierDramBankSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound emmuKvTierDramBankEntry emmuKvTierDramBank_entry_admitted

def emmuKvTierDiskStoreSubject : CodeSubject := code_subject "emmu-kv-tier-disk-store"
  sources: ["runtime/emmu-kv/tier-disk-store.ss" @@ "0fd157889875644a061ce351bf389bba", "std/lease/emmu-slab-arena.ss" @@ "630545a5b21a462064a04e23e4c78425", "std/lease/emmu-slab-storage.ss" @@ "489e1c2894753786b8e173590bd4579e"]
  spec:    ("dev/proofs/quint/emmu_kv_tier_disk_store_persistence_spec.qnt" @@ "4452f96e1f457ef03413be429ec6324d")
  oracle:  ("t/conformance/tier-disk-store-itf-conformance.ss" @@ "2e98877cad01ed3640e7785e78f73990")
def emmuKvTierDiskStoreDigest : String := "8ad56c58e317c1c6e014d260b886fa86"
def emmuKvTierDiskStoreProbes : List AdversarialProbe := [conformanceProbe "emmu-kv-tier-disk-store:itf-conformance", faultKillProbe "emmu-kv-tier-disk-store:non-vacuity-fault-kill", faultKillProbe "tier-disk-store:inplace-corrupt-self-heal"]
def emmuKvTierDiskStoreReceipt : RefutationReceipt := { subject := emmuKvTierDiskStoreSubject, targetDigest := emmuKvTierDiskStoreDigest, observations := emmuKvTierDiskStoreProbes.map (fun p => observedPass p emmuKvTierDiskStoreDigest) }
def emmuKvTierDiskStoreEntry : CodeBoundEntry := { layerName := "emmu-kv-tier-disk-store", subject := emmuKvTierDiskStoreSubject, probes := emmuKvTierDiskStoreProbes, digest := emmuKvTierDiskStoreDigest, receipt := emmuKvTierDiskStoreReceipt }
theorem emmuKvTierDiskStore_entry_admitted : emmuKvTierDiskStoreEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "emmu-kv-tier-disk-store" ["CodeBoundRoot"] emmuKvTierDiskStoreSubject emmuKvTierDiskStoreProbes emmuKvTierDiskStoreDigest [] (by decide) (by decide) (by decide) (by decide)
theorem emmuKvTierDiskStore_receipt_admitted : emmuKvTierDiskStoreReceipt.admitted emmuKvTierDiskStoreSubject emmuKvTierDiskStoreDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted emmuKvTierDiskStoreEntry emmuKvTierDiskStore_entry_admitted
theorem emmuKvTierDiskStore_subject_bound : emmuKvTierDiskStoreSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound emmuKvTierDiskStoreEntry emmuKvTierDiskStore_entry_admitted

def emmuKvFabricSessionSubject : CodeSubject := code_subject "emmu-kv-fabric-session"
  sources: ["std/lease/profile-bundle.ss" @@ "c6071c0e9b35206536a38f1eb92629bc", "runtime/emmu-kv/still-arena-ops.ss" @@ "68e0e8a4ce4d12537b86747c223ab5f3", "runtime/emmu-kv/container-lineage-ops.ss" @@ "cf98cee92f0b09bdbcefaff89981d70c", "runtime/emmu-kv/spec-memo-index.ss" @@ "7d6ce65f1038736c35618abe512f0141", "runtime/emmu-kv/epoch-continuation-ring.ss" @@ "e088dc134b23b1706266b083ce655948"]
  spec:    ("dev/proofs/quint/emmu_kv_fabric_session_spec.qnt" @@ "0aa7235f162710bcc8bd7e7d4246dba4")
  oracle:  ("t/conformance/fabric-session-itf-conformance.ss" @@ "3f8fbe5e0e49424c5c18f87336577150")
def emmuKvFabricSessionDigest : String := "f0ee420fb3ed439bb469c8364e220bda"
def emmuKvFabricSessionProbes : List AdversarialProbe := [conformanceProbe "emmu-kv-fabric-session:itf-conformance", faultKillProbe "emmu-kv-fabric-session:non-vacuity-fault-kill", concurrencyKillProbe "fabric-session:atomic-close-fence-barrier"]
def emmuKvFabricSessionReceipt : RefutationReceipt := { subject := emmuKvFabricSessionSubject, targetDigest := emmuKvFabricSessionDigest, observations := emmuKvFabricSessionProbes.map (fun p => observedPass p emmuKvFabricSessionDigest) }
def emmuKvFabricSessionEntry : CodeBoundEntry := { layerName := "emmu-kv-fabric-session", subject := emmuKvFabricSessionSubject, probes := emmuKvFabricSessionProbes, digest := emmuKvFabricSessionDigest, receipt := emmuKvFabricSessionReceipt }
theorem emmuKvFabricSession_entry_admitted : emmuKvFabricSessionEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "emmu-kv-fabric-session" ["CodeBoundRoot"] emmuKvFabricSessionSubject emmuKvFabricSessionProbes emmuKvFabricSessionDigest [] (by decide) (by decide) (by decide) (by decide)
theorem emmuKvFabricSession_receipt_admitted : emmuKvFabricSessionReceipt.admitted emmuKvFabricSessionSubject emmuKvFabricSessionDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted emmuKvFabricSessionEntry emmuKvFabricSession_entry_admitted
theorem emmuKvFabricSession_subject_bound : emmuKvFabricSessionSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound emmuKvFabricSessionEntry emmuKvFabricSession_entry_admitted

def actorDataPlaneLifecycleSubject : CodeSubject := code_subject "actor-data-plane-lifecycle"
  sources: ["runtime/emmu-kv/features/pd-slab-stage/stage.ss" @@ "2365d32c33f8ed3bcbd828267fe1d1d3", "runtime/concurrency/features/adaptive-actor-supervisor/supervisor.ss" @@ "d7223f94b9affed26403cfc366744b4e"]
  spec:    ("dev/proofs/quint/actor_data_plane_lifecycle_spec.qnt" @@ "181e3fd2491edf48021e4b5c1a575250")
  oracle:  ("t/conformance/actor-data-plane-lifecycle-itf-conformance.ss" @@ "f52d1196c0f549c73e96fddaab2148f6")
def actorDataPlaneLifecycleDigest : String := "9e0e2ce2961e80501f0df3063e37e9e8"
def actorDataPlaneLifecycleProbes : List AdversarialProbe := [conformanceProbe "actor-data-plane-lifecycle:itf-conformance", faultKillProbe "actor-data-plane-lifecycle:non-vacuity-fault-kill", concurrencyKillProbe "pd-slab-stage:no-closed-ct-zombie-after-purge"]
def actorDataPlaneLifecycleReceipt : RefutationReceipt := { subject := actorDataPlaneLifecycleSubject, targetDigest := actorDataPlaneLifecycleDigest, observations := actorDataPlaneLifecycleProbes.map (fun p => observedPass p actorDataPlaneLifecycleDigest) }
def actorDataPlaneLifecycleEntry : CodeBoundEntry := { layerName := "actor-data-plane-lifecycle", subject := actorDataPlaneLifecycleSubject, probes := actorDataPlaneLifecycleProbes, digest := actorDataPlaneLifecycleDigest, receipt := actorDataPlaneLifecycleReceipt }
theorem actorDataPlaneLifecycle_entry_admitted : actorDataPlaneLifecycleEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "actor-data-plane-lifecycle" ["CodeBoundRoot"] actorDataPlaneLifecycleSubject actorDataPlaneLifecycleProbes actorDataPlaneLifecycleDigest [] (by decide) (by decide) (by decide) (by decide)
theorem actorDataPlaneLifecycle_receipt_admitted : actorDataPlaneLifecycleReceipt.admitted actorDataPlaneLifecycleSubject actorDataPlaneLifecycleDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted actorDataPlaneLifecycleEntry actorDataPlaneLifecycle_entry_admitted
theorem actorDataPlaneLifecycle_subject_bound : actorDataPlaneLifecycleSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound actorDataPlaneLifecycleEntry actorDataPlaneLifecycle_entry_admitted

def clusterRouterEppLifecycleSubject : CodeSubject := code_subject "cluster-router-epp-lifecycle"
  sources: ["server/idwr-mesh/cluster-router-epp-state.ss" @@ "6603e10b8b160abc141a9c7f9a49e9ec", "server/idwr-mesh/cluster-router-epp-scoring.ss" @@ "af0c7a6c666a3ad270729de43c36ff80"]
  spec:    ("dev/proofs/quint/cluster_router_epp_sync_lifecycle_spec.qnt" @@ "f217d0c96ef6e2148f1d95efac6fa947")
  oracle:  ("t/conformance/cluster-router-epp-itf-conformance.ss" @@ "5db1651d20cbcb24cd8c832bc6f53174")
def clusterRouterEppLifecycleDigest : String := "d5ee3b179a3e0776a1da623bb94978bb"
def clusterRouterEppLifecycleProbes : List AdversarialProbe := [conformanceProbe "cluster-router-epp-lifecycle:itf-conformance", faultKillProbe "cluster-router-epp-lifecycle:non-vacuity-fault-kill", concurrencyKillProbe "cluster-router-epp:cas-exact-once-start-stop-race", boundaryKillProbe "cluster-router-epp:owner-fifo-reinsert-and-bounded-compaction"]
def clusterRouterEppLifecycleReceipt : RefutationReceipt := { subject := clusterRouterEppLifecycleSubject, targetDigest := clusterRouterEppLifecycleDigest, observations := clusterRouterEppLifecycleProbes.map (fun p => observedPass p clusterRouterEppLifecycleDigest) }
def clusterRouterEppLifecycleEntry : CodeBoundEntry := { layerName := "cluster-router-epp-lifecycle", subject := clusterRouterEppLifecycleSubject, probes := clusterRouterEppLifecycleProbes, digest := clusterRouterEppLifecycleDigest, receipt := clusterRouterEppLifecycleReceipt }
theorem clusterRouterEppLifecycle_entry_admitted : clusterRouterEppLifecycleEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "cluster-router-epp-lifecycle" ["CodeBoundRoot"] clusterRouterEppLifecycleSubject clusterRouterEppLifecycleProbes clusterRouterEppLifecycleDigest [] (by decide) (by decide) (by decide) (by decide)
theorem clusterRouterEppLifecycle_receipt_admitted : clusterRouterEppLifecycleReceipt.admitted clusterRouterEppLifecycleSubject clusterRouterEppLifecycleDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted clusterRouterEppLifecycleEntry clusterRouterEppLifecycle_entry_admitted
theorem clusterRouterEppLifecycle_subject_bound : clusterRouterEppLifecycleSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound clusterRouterEppLifecycleEntry clusterRouterEppLifecycle_entry_admitted

def byzantineEpistemicMeshSubject : CodeSubject := code_subject "byzantine-epistemic-mesh"
  sources: ["std/algorithms/byzantine-epistemic-mesh.ss" @@ "7966da0b8d1dc017786c627a32afcc3f"]
  spec:    ("dev/proofs/quint/byzantine_proof_carrying_epistemic_mesh_spec.qnt" @@ "42b44d1a8cf5f54d412313bef0215ee0")
  oracle:  ("t/conformance/byzantine-epistemic-mesh-itf-conformance.ss" @@ "4f8a6d6937837560da2a63a9ac9d94e9")
def byzantineEpistemicMeshDigest : String := "1e688e64c6a75cfe5281a348e77b13dc"
def byzantineEpistemicMeshProbes : List AdversarialProbe := [conformanceProbe "byzantine-epistemic-mesh:itf-conformance", faultKillProbe "byzantine-epistemic-mesh:non-vacuity-fault-kill", concurrencyKillProbe "byzantine-mesh:concurrent-revoke-vs-crdt-join-epoch-fence", boundaryKillProbe "byzantine-mesh:epoch-ceiling-saturation-and-pow2-guard"]
def byzantineEpistemicMeshReceipt : RefutationReceipt := { subject := byzantineEpistemicMeshSubject, targetDigest := byzantineEpistemicMeshDigest, observations := byzantineEpistemicMeshProbes.map (fun p => observedPass p byzantineEpistemicMeshDigest) }
def byzantineEpistemicMeshEntry : CodeBoundEntry := { layerName := "byzantine-epistemic-mesh", subject := byzantineEpistemicMeshSubject, probes := byzantineEpistemicMeshProbes, digest := byzantineEpistemicMeshDigest, receipt := byzantineEpistemicMeshReceipt }
theorem byzantineEpistemicMesh_entry_admitted : byzantineEpistemicMeshEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "byzantine-epistemic-mesh" ["CodeBoundRoot"] byzantineEpistemicMeshSubject byzantineEpistemicMeshProbes byzantineEpistemicMeshDigest [] (by decide) (by decide) (by decide) (by decide)
theorem byzantineEpistemicMesh_receipt_admitted : byzantineEpistemicMeshReceipt.admitted byzantineEpistemicMeshSubject byzantineEpistemicMeshDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted byzantineEpistemicMeshEntry byzantineEpistemicMesh_entry_admitted
theorem byzantineEpistemicMesh_subject_bound : byzantineEpistemicMeshSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound byzantineEpistemicMeshEntry byzantineEpistemicMesh_entry_admitted

def lockfreeTopicAndAffinityDirectorySubject : CodeSubject := code_subject "lockfree-topic-and-affinity-directory"
  sources: ["runtime/concurrency/topic-directory.ss" @@ "79a8dd23446c500fecdd9eedf0529d24"]
  spec:    ("dev/proofs/quint/lockfree_engine_index_and_topic_directory_spec.qnt" @@ "42b462886d7ed8f188b9d28323e3b2a9")
  oracle:  ("t/conformance/topic-directory-itf-conformance.ss" @@ "c2579f4fcbc5b82e9ed82715a99e426a")
def lockfreeTopicAndAffinityDirectoryDigest : String := "4d9bbc67fe4a4b14104daec493de665a"
def lockfreeTopicAndAffinityDirectoryProbes : List AdversarialProbe := [conformanceProbe "lockfree-topic-and-affinity-directory:itf-conformance", faultKillProbe "lockfree-topic-and-affinity-directory:non-vacuity-fault-kill", concurrencyKillProbe "topic-directory:concurrent-affinity-put-evict-epoch-fence", boundaryKillProbe "topic-directory:opaque-node-fanout-and-expert-bitmap-affinity"]
def lockfreeTopicAndAffinityDirectoryReceipt : RefutationReceipt := { subject := lockfreeTopicAndAffinityDirectorySubject, targetDigest := lockfreeTopicAndAffinityDirectoryDigest, observations := lockfreeTopicAndAffinityDirectoryProbes.map (fun p => observedPass p lockfreeTopicAndAffinityDirectoryDigest) }
def lockfreeTopicAndAffinityDirectoryEntry : CodeBoundEntry := { layerName := "lockfree-topic-and-affinity-directory", subject := lockfreeTopicAndAffinityDirectorySubject, probes := lockfreeTopicAndAffinityDirectoryProbes, digest := lockfreeTopicAndAffinityDirectoryDigest, receipt := lockfreeTopicAndAffinityDirectoryReceipt }
theorem lockfreeTopicAndAffinityDirectory_entry_admitted : lockfreeTopicAndAffinityDirectoryEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "lockfree-topic-and-affinity-directory" ["CodeBoundRoot"] lockfreeTopicAndAffinityDirectorySubject lockfreeTopicAndAffinityDirectoryProbes lockfreeTopicAndAffinityDirectoryDigest [] (by decide) (by decide) (by decide) (by decide)
theorem lockfreeTopicAndAffinityDirectory_receipt_admitted : lockfreeTopicAndAffinityDirectoryReceipt.admitted lockfreeTopicAndAffinityDirectorySubject lockfreeTopicAndAffinityDirectoryDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted lockfreeTopicAndAffinityDirectoryEntry lockfreeTopicAndAffinityDirectory_entry_admitted
theorem lockfreeTopicAndAffinityDirectory_subject_bound : lockfreeTopicAndAffinityDirectorySubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound lockfreeTopicAndAffinityDirectoryEntry lockfreeTopicAndAffinityDirectory_entry_admitted

def clusterTrafficGovernanceSyncSubject : CodeSubject := code_subject "cluster-traffic-governance-sync"
  sources: ["server/idwr-mesh/cluster-traffic-governance-state.ss" @@ "8720bd9a572417f9d22c6069abd2d8a0"]
  spec:    ("dev/proofs/quint/cluster_traffic_governance_sync_spec.qnt" @@ "7549822f562184b5fc88c96fcf70123b")
  oracle:  ("t/conformance/cluster-traffic-governance-itf-conformance.ss" @@ "75b2a77ee5d527337a039a11f2926fbc")
def clusterTrafficGovernanceSyncDigest : String := "5610d86d20a2409b3cff91fc0b4b54c7"
def clusterTrafficGovernanceSyncProbes : List AdversarialProbe := [conformanceProbe "cluster-traffic-governance-sync:itf-conformance", faultKillProbe "cluster-traffic-governance-sync:non-vacuity-fault-kill", boundaryKillProbe "cluster-traffic-governance:canary-weight-clamp-and-lossless-reclaim", concurrencyKillProbe "cluster-traffic-governance:concurrent-proto-clamp-vs-admit-and-snapshot"]
def clusterTrafficGovernanceSyncReceipt : RefutationReceipt := { subject := clusterTrafficGovernanceSyncSubject, targetDigest := clusterTrafficGovernanceSyncDigest, observations := clusterTrafficGovernanceSyncProbes.map (fun p => observedPass p clusterTrafficGovernanceSyncDigest) }
def clusterTrafficGovernanceSyncEntry : CodeBoundEntry := { layerName := "cluster-traffic-governance-sync", subject := clusterTrafficGovernanceSyncSubject, probes := clusterTrafficGovernanceSyncProbes, digest := clusterTrafficGovernanceSyncDigest, receipt := clusterTrafficGovernanceSyncReceipt }
theorem clusterTrafficGovernanceSync_entry_admitted : clusterTrafficGovernanceSyncEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "cluster-traffic-governance-sync" ["CodeBoundRoot"] clusterTrafficGovernanceSyncSubject clusterTrafficGovernanceSyncProbes clusterTrafficGovernanceSyncDigest [] (by decide) (by decide) (by decide) (by decide)
theorem clusterTrafficGovernanceSync_receipt_admitted : clusterTrafficGovernanceSyncReceipt.admitted clusterTrafficGovernanceSyncSubject clusterTrafficGovernanceSyncDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted clusterTrafficGovernanceSyncEntry clusterTrafficGovernanceSync_entry_admitted
theorem clusterTrafficGovernanceSync_subject_bound : clusterTrafficGovernanceSyncSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound clusterTrafficGovernanceSyncEntry clusterTrafficGovernanceSync_entry_admitted

def epistemicDecisionCollapseSubject : CodeSubject := code_subject "epistemic-decision-collapse"
  sources: ["std/algorithms/epistemic-decision-collapse.ss" @@ "3b7eacebb98980fba3c9b3b66f5a62a7"]
  spec:    ("dev/proofs/quint/epistemic_decision_collapse_spec.qnt" @@ "f3a0a469f09962408ff21820057fe879")
  oracle:  ("t/conformance/epistemic-decision-collapse-itf-conformance.ss" @@ "c4e8bd1ead19b0d305843dcbb3ecfc5c")
def epistemicDecisionCollapseDigest : String := "1c9c368758f7f0bc65025feb6782ef09"
def epistemicDecisionCollapseProbes : List AdversarialProbe := [conformanceProbe "epistemic-decision-collapse:itf-conformance", faultKillProbe "epistemic-decision-collapse:non-vacuity-fault-kill", concurrencyKillProbe "epistemic-decision-collapse:concurrent-commit-fact-change-vs-lookup-fast", boundaryKillProbe "epistemic-decision-collapse:pow2-guard-negative-winner-and-bit-epoch"]
def epistemicDecisionCollapseReceipt : RefutationReceipt := { subject := epistemicDecisionCollapseSubject, targetDigest := epistemicDecisionCollapseDigest, observations := epistemicDecisionCollapseProbes.map (fun p => observedPass p epistemicDecisionCollapseDigest) }
def epistemicDecisionCollapseEntry : CodeBoundEntry := { layerName := "epistemic-decision-collapse", subject := epistemicDecisionCollapseSubject, probes := epistemicDecisionCollapseProbes, digest := epistemicDecisionCollapseDigest, receipt := epistemicDecisionCollapseReceipt }
theorem epistemicDecisionCollapse_entry_admitted : epistemicDecisionCollapseEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "epistemic-decision-collapse" ["CodeBoundRoot"] epistemicDecisionCollapseSubject epistemicDecisionCollapseProbes epistemicDecisionCollapseDigest [] (by decide) (by decide) (by decide) (by decide)
theorem epistemicDecisionCollapse_receipt_admitted : epistemicDecisionCollapseReceipt.admitted epistemicDecisionCollapseSubject epistemicDecisionCollapseDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted epistemicDecisionCollapseEntry epistemicDecisionCollapse_entry_admitted
theorem epistemicDecisionCollapse_subject_bound : epistemicDecisionCollapseSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound epistemicDecisionCollapseEntry epistemicDecisionCollapse_entry_admitted

def cartridgeRevocationCoherencySubject : CodeSubject := code_subject "cartridge-revocation-coherency"
  sources: ["std/algorithms/proof-carrying-skill-cartridge.ss" @@ "4a80bb128112bb107a36c4ddb8dfa59a", "std/algorithms/epistemic-decision-collapse.ss" @@ "3b7eacebb98980fba3c9b3b66f5a62a7"]
  spec:    ("dev/proofs/quint/cartridge_revocation_coherency_spec.qnt" @@ "8d284d07cac86130954beb52b82a8561")
  oracle:  ("t/conformance/cartridge-revocation-coherency-itf-conformance.ss" @@ "95282c6993bbbf3111f6e444c0fe8584")
def cartridgeRevocationCoherencyDigest : String := "c35930c9965b922114438ae0d55d26f3"
def cartridgeRevocationCoherencyProbes : List AdversarialProbe := [conformanceProbe "cartridge-revocation-coherency:itf-conformance", faultKillProbe "cartridge-revocation-coherency:non-vacuity-fault-kill", concurrencyKillProbe "cartridge-revocation-coherency:concurrent-revoke-vs-seed-and-lookup", boundaryKillProbe "cartridge-revocation-coherency:negative-ns-reject-and-pow2-guard"]
def cartridgeRevocationCoherencyReceipt : RefutationReceipt := { subject := cartridgeRevocationCoherencySubject, targetDigest := cartridgeRevocationCoherencyDigest, observations := cartridgeRevocationCoherencyProbes.map (fun p => observedPass p cartridgeRevocationCoherencyDigest) }
def cartridgeRevocationCoherencyEntry : CodeBoundEntry := { layerName := "cartridge-revocation-coherency", subject := cartridgeRevocationCoherencySubject, probes := cartridgeRevocationCoherencyProbes, digest := cartridgeRevocationCoherencyDigest, receipt := cartridgeRevocationCoherencyReceipt }
theorem cartridgeRevocationCoherency_entry_admitted : cartridgeRevocationCoherencyEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "cartridge-revocation-coherency" ["CodeBoundRoot"] cartridgeRevocationCoherencySubject cartridgeRevocationCoherencyProbes cartridgeRevocationCoherencyDigest [] (by decide) (by decide) (by decide) (by decide)
theorem cartridgeRevocationCoherency_receipt_admitted : cartridgeRevocationCoherencyReceipt.admitted cartridgeRevocationCoherencySubject cartridgeRevocationCoherencyDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted cartridgeRevocationCoherencyEntry cartridgeRevocationCoherency_entry_admitted
theorem cartridgeRevocationCoherency_subject_bound : cartridgeRevocationCoherencySubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound cartridgeRevocationCoherencyEntry cartridgeRevocationCoherency_entry_admitted

def counterfactualCausalRefutationSubject : CodeSubject := code_subject "counterfactual-causal-refutation"
  sources: ["std/algorithms/counterfactual-causal-refutation.ss" @@ "7acbfb64afa72fdbbda8e5417743aa87"]
  spec:    ("dev/proofs/quint/counterfactual_causal_refutation_spec.qnt" @@ "7fb50402e895a40409357f1b4aaaa248")
  oracle:  ("t/conformance/counterfactual-causal-refutation-itf-conformance.ss" @@ "86c3417fad0963ee29a6ec91ac72a144")
def counterfactualCausalRefutationDigest : String := "affe807dff52ca1127ddb40a2c7926db"
def counterfactualCausalRefutationProbes : List AdversarialProbe := [conformanceProbe "counterfactual-causal-refutation:itf-conformance", faultKillProbe "counterfactual-causal-refutation:non-vacuity-fault-kill", concurrencyKillProbe "counterfactual-causal-refutation:concurrent-seqlock-safe-and-gate-stress", boundaryKillProbe "counterfactual-causal-refutation:cost-dominance-clamp-and-censorship-defense"]
def counterfactualCausalRefutationReceipt : RefutationReceipt := { subject := counterfactualCausalRefutationSubject, targetDigest := counterfactualCausalRefutationDigest, observations := counterfactualCausalRefutationProbes.map (fun p => observedPass p counterfactualCausalRefutationDigest) }
def counterfactualCausalRefutationEntry : CodeBoundEntry := { layerName := "counterfactual-causal-refutation", subject := counterfactualCausalRefutationSubject, probes := counterfactualCausalRefutationProbes, digest := counterfactualCausalRefutationDigest, receipt := counterfactualCausalRefutationReceipt }
theorem counterfactualCausalRefutation_entry_admitted : counterfactualCausalRefutationEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "counterfactual-causal-refutation" ["CodeBoundRoot"] counterfactualCausalRefutationSubject counterfactualCausalRefutationProbes counterfactualCausalRefutationDigest [] (by decide) (by decide) (by decide) (by decide)
theorem counterfactualCausalRefutation_receipt_admitted : counterfactualCausalRefutationReceipt.admitted counterfactualCausalRefutationSubject counterfactualCausalRefutationDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted counterfactualCausalRefutationEntry counterfactualCausalRefutation_entry_admitted
theorem counterfactualCausalRefutation_subject_bound : counterfactualCausalRefutationSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound counterfactualCausalRefutationEntry counterfactualCausalRefutation_entry_admitted

def stateHandoffSyncAndSealSubject : CodeSubject := code_subject "state-handoff-sync-and-seal"
  sources: ["server/idwr-mesh/state-handoff-state.ss" @@ "304a9b31cfaebec765ccd07396fd5735", "server/idwr-mesh/state-handoff-routes.ss" @@ "ec052ac7bb54ffa7cb62891f4ac96b5b", "server/idwr-mesh/state-handoff-codec.ss" @@ "0e930b073f789fc2f5debec7cb247601"]
  spec:    ("dev/proofs/quint/state_handoff_sync_seal_spec.qnt" @@ "0b977af0628593c877c5f2d323f966e4")
  oracle:  ("t/conformance/state-handoff-sync-seal-itf-conformance.ss" @@ "42202c1de7087a5cdb06e770f9ffbb6c")
def stateHandoffSyncAndSealDigest : String := "6641073a064837a62d05db787b07b6ee"
def stateHandoffSyncAndSealProbes : List AdversarialProbe := [conformanceProbe "state-handoff-sync-and-seal:itf-conformance", faultKillProbe "state-handoff-sync-and-seal:non-vacuity-fault-kill", concurrencyKillProbe "state-handoff:concurrent-import-evict-and-telemetry-stress", boundaryKillProbe "state-handoff:negative-tenant-aba-fifo-and-cap-shrink"]
def stateHandoffSyncAndSealReceipt : RefutationReceipt := { subject := stateHandoffSyncAndSealSubject, targetDigest := stateHandoffSyncAndSealDigest, observations := stateHandoffSyncAndSealProbes.map (fun p => observedPass p stateHandoffSyncAndSealDigest) }
def stateHandoffSyncAndSealEntry : CodeBoundEntry := { layerName := "state-handoff-sync-and-seal", subject := stateHandoffSyncAndSealSubject, probes := stateHandoffSyncAndSealProbes, digest := stateHandoffSyncAndSealDigest, receipt := stateHandoffSyncAndSealReceipt }
theorem stateHandoffSyncAndSeal_entry_admitted : stateHandoffSyncAndSealEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "state-handoff-sync-and-seal" ["CodeBoundRoot"] stateHandoffSyncAndSealSubject stateHandoffSyncAndSealProbes stateHandoffSyncAndSealDigest [] (by decide) (by decide) (by decide) (by decide)
theorem stateHandoffSyncAndSeal_receipt_admitted : stateHandoffSyncAndSealReceipt.admitted stateHandoffSyncAndSealSubject stateHandoffSyncAndSealDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted stateHandoffSyncAndSealEntry stateHandoffSyncAndSeal_entry_admitted
theorem stateHandoffSyncAndSeal_subject_bound : stateHandoffSyncAndSealSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound stateHandoffSyncAndSealEntry stateHandoffSyncAndSeal_entry_admitted

def epistemicTraceJitGossipSubject : CodeSubject := code_subject "epistemic-trace-jit-gossip"
  sources: ["runtime/decode/epistemic-trace-jit.ss" @@ "0b7de3cfda7576722bc43d267f620d67"]
  spec:    ("dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit.qnt" @@ "df9504c32601436bd54d2ade8cc45da9")
  oracle:  ("t/conformance/epistemic-trace-jit-gossip-itf-conformance.ss" @@ "bdb2d001d1dbb957f9880d54d8cd03f2")
def epistemicTraceJitGossipDigest : String := "cb86d6e1c437b96f386f2c3d2736d45b"
def epistemicTraceJitGossipProbes : List AdversarialProbe := [conformanceProbe "epistemic-trace-jit-gossip:itf-conformance", faultKillProbe "epistemic-trace-jit-gossip:non-vacuity-fault-kill", boundaryKillProbe "epistemic-trace-jit:byzantine-downgrade-shield-window-and-empty-anchor", faultKillProbe "epistemic-trace-jit:wire-tamper-cross-model-oversize-and-quotient-idempotence"]
def epistemicTraceJitGossipReceipt : RefutationReceipt := { subject := epistemicTraceJitGossipSubject, targetDigest := epistemicTraceJitGossipDigest, observations := epistemicTraceJitGossipProbes.map (fun p => observedPass p epistemicTraceJitGossipDigest) }
def epistemicTraceJitGossipEntry : CodeBoundEntry := { layerName := "epistemic-trace-jit-gossip", subject := epistemicTraceJitGossipSubject, probes := epistemicTraceJitGossipProbes, digest := epistemicTraceJitGossipDigest, receipt := epistemicTraceJitGossipReceipt }
theorem epistemicTraceJitGossip_entry_admitted : epistemicTraceJitGossipEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "epistemic-trace-jit-gossip" ["CodeBoundRoot"] epistemicTraceJitGossipSubject epistemicTraceJitGossipProbes epistemicTraceJitGossipDigest [] (by decide) (by decide) (by decide) (by decide)
theorem epistemicTraceJitGossip_receipt_admitted : epistemicTraceJitGossipReceipt.admitted epistemicTraceJitGossipSubject epistemicTraceJitGossipDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted epistemicTraceJitGossipEntry epistemicTraceJitGossip_entry_admitted
theorem epistemicTraceJitGossip_subject_bound : epistemicTraceJitGossipSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound epistemicTraceJitGossipEntry epistemicTraceJitGossip_entry_admitted

def prewarmEgraphAutolockSubject : CodeSubject := code_subject "prewarm-egraph-autolock"
  sources: ["runtime/decode/prewarm-egraph-autolock.ss" @@ "fbce7810620ba793bcaf777636514a34"]
  spec:    ("dev/proofs/quint/persistent-cps-mimo-trace-jit/prewarm_egraph_autolock.qnt" @@ "a77558c2099fcf31a6bc340637e90c4a")
  oracle:  ("t/conformance/prewarm-egraph-autolock-itf-conformance.ss" @@ "f736f7f2f09f4cb76afcb29432e154a5")
def prewarmEgraphAutolockDigest : String := "885817a12c850c37d71768fe44c30bba"
def prewarmEgraphAutolockProbes : List AdversarialProbe := [conformanceProbe "prewarm-egraph-autolock:itf-conformance", faultKillProbe "prewarm-egraph-autolock:non-vacuity-fault-kill", boundaryKillProbe "prewarm-egraph-autolock:occupancy-overflow-sram-ceiling-and-dedup", faultKillProbe "prewarm-egraph-autolock:zero-ulp-rewrite-rejection-and-hardware-envelope"]
def prewarmEgraphAutolockReceipt : RefutationReceipt := { subject := prewarmEgraphAutolockSubject, targetDigest := prewarmEgraphAutolockDigest, observations := prewarmEgraphAutolockProbes.map (fun p => observedPass p prewarmEgraphAutolockDigest) }
def prewarmEgraphAutolockEntry : CodeBoundEntry := { layerName := "prewarm-egraph-autolock", subject := prewarmEgraphAutolockSubject, probes := prewarmEgraphAutolockProbes, digest := prewarmEgraphAutolockDigest, receipt := prewarmEgraphAutolockReceipt }
theorem prewarmEgraphAutolock_entry_admitted : prewarmEgraphAutolockEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "prewarm-egraph-autolock" ["CodeBoundRoot"] prewarmEgraphAutolockSubject prewarmEgraphAutolockProbes prewarmEgraphAutolockDigest [] (by decide) (by decide) (by decide) (by decide)
theorem prewarmEgraphAutolock_receipt_admitted : prewarmEgraphAutolockReceipt.admitted prewarmEgraphAutolockSubject prewarmEgraphAutolockDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted prewarmEgraphAutolockEntry prewarmEgraphAutolock_entry_admitted
theorem prewarmEgraphAutolock_subject_bound : prewarmEgraphAutolockSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound prewarmEgraphAutolockEntry prewarmEgraphAutolock_entry_admitted

def geometricWaveHorizonSubject : CodeSubject := code_subject "geometric-wave-horizon"
  sources: ["runtime/decode/geometric-wave-horizon.ss" @@ "008479654eaff83962521c7cdb789975", "runtime/decode/epistemic-wave-governor.ss" @@ "dc68e654f60d6cef2da149b87223658a"]
  spec:    ("dev/proofs/quint/geometric_wave_horizon_spec.qnt" @@ "07111a10d6b9c53677d395407b74809e")
  oracle:  ("t/conformance/geometric-wave-horizon-itf-conformance.ss" @@ "ee9b2cc1b32a72510f520915fa6ac785")
def geometricWaveHorizonDigest : String := "a09283da1d824add9d9ae79d15630ef6"
def geometricWaveHorizonProbes : List AdversarialProbe := [conformanceProbe "geometric-wave-horizon:itf-conformance", faultKillProbe "geometric-wave-horizon:non-vacuity-fault-kill", boundaryKillProbe "geometric-wave-horizon:boundary-occupancy-and-governor-math", concurrencyKillProbe "geometric-wave-horizon:concurrent-prewarm-stats-and-shape-memo-poisoning"]
def geometricWaveHorizonReceipt : RefutationReceipt := { subject := geometricWaveHorizonSubject, targetDigest := geometricWaveHorizonDigest, observations := geometricWaveHorizonProbes.map (fun p => observedPass p geometricWaveHorizonDigest) }
def geometricWaveHorizonEntry : CodeBoundEntry := { layerName := "geometric-wave-horizon", subject := geometricWaveHorizonSubject, probes := geometricWaveHorizonProbes, digest := geometricWaveHorizonDigest, receipt := geometricWaveHorizonReceipt }
theorem geometricWaveHorizon_entry_admitted : geometricWaveHorizonEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "geometric-wave-horizon" ["CodeBoundRoot"] geometricWaveHorizonSubject geometricWaveHorizonProbes geometricWaveHorizonDigest [] (by decide) (by decide) (by decide) (by decide)
theorem geometricWaveHorizon_receipt_admitted : geometricWaveHorizonReceipt.admitted geometricWaveHorizonSubject geometricWaveHorizonDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted geometricWaveHorizonEntry geometricWaveHorizon_entry_admitted
theorem geometricWaveHorizon_subject_bound : geometricWaveHorizonSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound geometricWaveHorizonEntry geometricWaveHorizon_entry_admitted

def directReplyQuorumAndFenceSubject : CodeSubject := code_subject "direct-reply-quorum-and-fence"
  sources: ["runtime/concurrency/race-coordinator.ss" @@ "fbc1c79b750803e666890863f0b6c0fb"]
  spec:    ("dev/proofs/quint/actor-race-quorum-stream/direct_reply_quorum_and_fence_spec.qnt" @@ "a857965c9ecbedc98b4072412a3923b9")
  oracle:  ("t/conformance/direct-reply-quorum-and-fence-itf-conformance.ss" @@ "a3c8ec59478c0544079d368cde6ec560")
def directReplyQuorumAndFenceDigest : String := "d93c91c32542df6ba3142c523f4c140c"
def directReplyQuorumAndFenceProbes : List AdversarialProbe := [conformanceProbe "direct-reply-quorum-and-fence:itf-conformance", faultKillProbe "direct-reply-quorum-and-fence:non-vacuity-fault-kill", concurrencyKillProbe "direct-reply-quorum-and-fence:concurrent-race-calm-and-fence-stress", boundaryKillProbe "direct-reply-quorum-and-fence:oob-overflow-and-monotone-quorum"]
def directReplyQuorumAndFenceReceipt : RefutationReceipt := { subject := directReplyQuorumAndFenceSubject, targetDigest := directReplyQuorumAndFenceDigest, observations := directReplyQuorumAndFenceProbes.map (fun p => observedPass p directReplyQuorumAndFenceDigest) }
def directReplyQuorumAndFenceEntry : CodeBoundEntry := { layerName := "direct-reply-quorum-and-fence", subject := directReplyQuorumAndFenceSubject, probes := directReplyQuorumAndFenceProbes, digest := directReplyQuorumAndFenceDigest, receipt := directReplyQuorumAndFenceReceipt }
theorem directReplyQuorumAndFence_entry_admitted : directReplyQuorumAndFenceEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "direct-reply-quorum-and-fence" ["CodeBoundRoot"] directReplyQuorumAndFenceSubject directReplyQuorumAndFenceProbes directReplyQuorumAndFenceDigest [] (by decide) (by decide) (by decide) (by decide)
theorem directReplyQuorumAndFence_receipt_admitted : directReplyQuorumAndFenceReceipt.admitted directReplyQuorumAndFenceSubject directReplyQuorumAndFenceDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted directReplyQuorumAndFenceEntry directReplyQuorumAndFence_entry_admitted
theorem directReplyQuorumAndFence_subject_bound : directReplyQuorumAndFenceSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound directReplyQuorumAndFenceEntry directReplyQuorumAndFence_entry_admitted

def microStreamBrokerSubject : CodeSubject := code_subject "micro-stream-broker"
  sources: ["runtime/concurrency/micro-stream.ss" @@ "6159e720bafc0838200a0bb33468aa2a"]
  spec:    ("dev/proofs/quint/actor-race-quorum-stream/micro_stream_broker_spec.qnt" @@ "f95e5a534868f51a3552ea00a846e721")
  oracle:  ("t/conformance/micro-stream-broker-itf-conformance.ss" @@ "bfaa355b3b352b1c4685c8c8afe20eda")
def microStreamBrokerDigest : String := "6ce9bb8c2fa2793348d4709f61bdf67d"
def microStreamBrokerProbes : List AdversarialProbe := [conformanceProbe "micro-stream-broker:itf-conformance", faultKillProbe "micro-stream-broker:non-vacuity-fault-kill", concurrencyKillProbe "micro-stream-broker:concurrent-dekker-wake-piggyback-and-nonneg-pending", boundaryKillProbe "micro-stream-broker:fair-alternation-and-atomic-receipt-fail-closed"]
def microStreamBrokerReceipt : RefutationReceipt := { subject := microStreamBrokerSubject, targetDigest := microStreamBrokerDigest, observations := microStreamBrokerProbes.map (fun p => observedPass p microStreamBrokerDigest) }
def microStreamBrokerEntry : CodeBoundEntry := { layerName := "micro-stream-broker", subject := microStreamBrokerSubject, probes := microStreamBrokerProbes, digest := microStreamBrokerDigest, receipt := microStreamBrokerReceipt }
theorem microStreamBroker_entry_admitted : microStreamBrokerEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map "micro-stream-broker" ["CodeBoundRoot"] microStreamBrokerSubject microStreamBrokerProbes microStreamBrokerDigest [] (by decide) (by decide) (by decide) (by decide)
theorem microStreamBroker_receipt_admitted : microStreamBrokerReceipt.admitted microStreamBrokerSubject microStreamBrokerDigest = true := CodeBoundEntry.admitted_implies_receipt_admitted microStreamBrokerEntry microStreamBroker_entry_admitted
theorem microStreamBroker_subject_bound : microStreamBrokerSubject.boundToRealCode = true := CodeBoundEntry.admitted_implies_subject_bound microStreamBrokerEntry microStreamBroker_entry_admitted
def allLiveSubjects : List CodeSubject :=
  [ turnQuiescentConfigGovernorSubject, bankedGdnPoolAndSafeQuotientSubject, emmuKvBranchStealTableSubject, emmuKvTierDramBankSubject, emmuKvTierDiskStoreSubject, emmuKvFabricSessionSubject, actorDataPlaneLifecycleSubject, clusterRouterEppLifecycleSubject, byzantineEpistemicMeshSubject, lockfreeTopicAndAffinityDirectorySubject, clusterTrafficGovernanceSyncSubject, epistemicDecisionCollapseSubject, cartridgeRevocationCoherencySubject, counterfactualCausalRefutationSubject, stateHandoffSyncAndSealSubject, epistemicTraceJitGossipSubject, prewarmEgraphAutolockSubject, geometricWaveHorizonSubject, directReplyQuorumAndFenceSubject, microStreamBrokerSubject ]

def allLiveEntries : List CodeBoundEntry :=
  [ turnQuiescentConfigGovernorEntry, bankedGdnPoolAndSafeQuotientEntry, emmuKvBranchStealTableEntry, emmuKvTierDramBankEntry, emmuKvTierDiskStoreEntry, emmuKvFabricSessionEntry, actorDataPlaneLifecycleEntry, clusterRouterEppLifecycleEntry, byzantineEpistemicMeshEntry, lockfreeTopicAndAffinityDirectoryEntry, clusterTrafficGovernanceSyncEntry, epistemicDecisionCollapseEntry, cartridgeRevocationCoherencyEntry, counterfactualCausalRefutationEntry, stateHandoffSyncAndSealEntry, epistemicTraceJitGossipEntry, prewarmEgraphAutolockEntry, geometricWaveHorizonEntry, directReplyQuorumAndFenceEntry, microStreamBrokerEntry ]

theorem all_live_subjects_bound :
    allLiveSubjects.all CodeSubject.boundToRealCode = true := by
  simp [allLiveSubjects, turnQuiescentConfigGovernor_subject_bound, bankedGdnPoolAndSafeQuotient_subject_bound, emmuKvBranchStealTable_subject_bound, emmuKvTierDramBank_subject_bound, emmuKvTierDiskStore_subject_bound, emmuKvFabricSession_subject_bound, actorDataPlaneLifecycle_subject_bound, clusterRouterEppLifecycle_subject_bound, byzantineEpistemicMesh_subject_bound, lockfreeTopicAndAffinityDirectory_subject_bound, clusterTrafficGovernanceSync_subject_bound, epistemicDecisionCollapse_subject_bound, cartridgeRevocationCoherency_subject_bound, counterfactualCausalRefutation_subject_bound, stateHandoffSyncAndSeal_subject_bound, epistemicTraceJitGossip_subject_bound, prewarmEgraphAutolock_subject_bound, geometricWaveHorizon_subject_bound, directReplyQuorumAndFence_subject_bound, microStreamBroker_subject_bound]

theorem all_live_entries_admitted :
    allLiveEntries.all CodeBoundEntry.admitted = true := by
  simp [allLiveEntries, turnQuiescentConfigGovernor_entry_admitted, bankedGdnPoolAndSafeQuotient_entry_admitted, emmuKvBranchStealTable_entry_admitted, emmuKvTierDramBank_entry_admitted, emmuKvTierDiskStore_entry_admitted, emmuKvFabricSession_entry_admitted, actorDataPlaneLifecycle_entry_admitted, clusterRouterEppLifecycle_entry_admitted, byzantineEpistemicMesh_entry_admitted, lockfreeTopicAndAffinityDirectory_entry_admitted, clusterTrafficGovernanceSync_entry_admitted, epistemicDecisionCollapse_entry_admitted, cartridgeRevocationCoherency_entry_admitted, counterfactualCausalRefutation_entry_admitted, stateHandoffSyncAndSeal_entry_admitted, epistemicTraceJitGossip_entry_admitted, prewarmEgraphAutolock_entry_admitted, geometricWaveHorizon_entry_admitted, directReplyQuorumAndFence_entry_admitted, microStreamBroker_entry_admitted]

end Kontinuum.LiveRefutationReceipts
