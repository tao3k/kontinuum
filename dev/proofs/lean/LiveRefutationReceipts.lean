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
def turnQuiescentConfigGovernorSubject : CodeSubject :=
  code_subject "turn-quiescent-config-governor"
    sources: ["std/algorithms/turn-quiescent-config-governor.ss" @@ "ee4523264a97d61ff04ead19625174c3"]
    spec:    ("dev/proofs/quint/turn_quiescent_config_shadow_evolution_spec.qnt" @@ "240e471b45b56d14818e49aec1a360ed")
    oracle:  ("t/conformance/turn-quiescent-itf-conformance.ss" @@ "44634762b9c107c02b73b177cffa62d1")

def turnQuiescentConfigGovernorDigest : String :=
  "11a6955f4352b63f02e0e6687725847f"

def turnQuiescentConfigGovernorProbes : List AdversarialProbe :=
  [ conformanceProbe "turn-quiescent-config-governor:itf-conformance",
    faultKillProbe "turn-quiescent-config-governor:non-vacuity-fault-kill" ]

def turnQuiescentConfigGovernorReceipt : RefutationReceipt :=
  code_bound_receipt turnQuiescentConfigGovernorSubject
    digest:       turnQuiescentConfigGovernorDigest
    observations: [ observedPass (conformanceProbe "turn-quiescent-config-governor:itf-conformance") turnQuiescentConfigGovernorDigest,
                    observedPass (faultKillProbe "turn-quiescent-config-governor:non-vacuity-fault-kill") turnQuiescentConfigGovernorDigest ]

def turnQuiescentConfigGovernorEntry : CodeBoundEntry :=
  { layerName := "turn-quiescent-config-governor"
    subject := turnQuiescentConfigGovernorSubject
    probes := turnQuiescentConfigGovernorProbes
    digest := turnQuiescentConfigGovernorDigest
    receipt := turnQuiescentConfigGovernorReceipt }

theorem turnQuiescentConfigGovernor_entry_admitted :
    turnQuiescentConfigGovernorEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "turn-quiescent-config-governor" ["CodeBoundRoot"]
    turnQuiescentConfigGovernorSubject turnQuiescentConfigGovernorProbes turnQuiescentConfigGovernorDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem turnQuiescentConfigGovernor_receipt_admitted :
    turnQuiescentConfigGovernorReceipt.admitted turnQuiescentConfigGovernorSubject turnQuiescentConfigGovernorDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted turnQuiescentConfigGovernorEntry turnQuiescentConfigGovernor_entry_admitted

theorem turnQuiescentConfigGovernor_subject_bound :
    turnQuiescentConfigGovernorSubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound turnQuiescentConfigGovernorEntry turnQuiescentConfigGovernor_entry_admitted

def bankedGdnPoolAndSafeQuotientSubject : CodeSubject :=
  code_subject "banked-gdn-pool-and-safe-quotient"
    sources: [
      "runtime/decode/banked-gdn-pool.ss" @@ "327cfda5efc475ad86b940aab50c48aa",
      "runtime/decode/canonical-quotient-verifier.ss" @@ "ea331a081220589e10445830e5d289b0"
    ]
    spec:    ("dev/proofs/quint/shannon-entropy-bpat/banked_gdn_pool_and_safe_quotient_spec.qnt" @@ "e1ddc74716798dbba1ec4d40170fc038")
    oracle:  ("t/conformance/banked-gdn-quotient-itf-conformance.ss" @@ "64c738ff3a08a7df34d9f6810222de1b")

def bankedGdnPoolAndSafeQuotientDigest : String :=
  "feba9d8fd856cfd0569b78d44d8c6c6a"

def bankedGdnPoolAndSafeQuotientProbes : List AdversarialProbe :=
  [ conformanceProbe "banked-gdn-pool-and-safe-quotient:itf-conformance",
    faultKillProbe "banked-gdn-pool-and-safe-quotient:non-vacuity-fault-kill",
    permutationKillProbe "canonical-quotient:sibling-order-invariance" ]

def bankedGdnPoolAndSafeQuotientReceipt : RefutationReceipt :=
  code_bound_receipt bankedGdnPoolAndSafeQuotientSubject
    digest:       bankedGdnPoolAndSafeQuotientDigest
    observations: [ observedPass (conformanceProbe "banked-gdn-pool-and-safe-quotient:itf-conformance") bankedGdnPoolAndSafeQuotientDigest,
                    observedPass (faultKillProbe "banked-gdn-pool-and-safe-quotient:non-vacuity-fault-kill") bankedGdnPoolAndSafeQuotientDigest,
                    observedPass (permutationKillProbe "canonical-quotient:sibling-order-invariance") bankedGdnPoolAndSafeQuotientDigest ]

def bankedGdnPoolAndSafeQuotientEntry : CodeBoundEntry :=
  { layerName := "banked-gdn-pool-and-safe-quotient"
    subject := bankedGdnPoolAndSafeQuotientSubject
    probes := bankedGdnPoolAndSafeQuotientProbes
    digest := bankedGdnPoolAndSafeQuotientDigest
    receipt := bankedGdnPoolAndSafeQuotientReceipt }

theorem bankedGdnPoolAndSafeQuotient_entry_admitted :
    bankedGdnPoolAndSafeQuotientEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "banked-gdn-pool-and-safe-quotient" ["CodeBoundRoot"]
    bankedGdnPoolAndSafeQuotientSubject bankedGdnPoolAndSafeQuotientProbes bankedGdnPoolAndSafeQuotientDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem bankedGdnPoolAndSafeQuotient_receipt_admitted :
    bankedGdnPoolAndSafeQuotientReceipt.admitted bankedGdnPoolAndSafeQuotientSubject bankedGdnPoolAndSafeQuotientDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted bankedGdnPoolAndSafeQuotientEntry bankedGdnPoolAndSafeQuotient_entry_admitted

theorem bankedGdnPoolAndSafeQuotient_subject_bound :
    bankedGdnPoolAndSafeQuotientSubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound bankedGdnPoolAndSafeQuotientEntry bankedGdnPoolAndSafeQuotient_entry_admitted

def emmuKvBranchStealTableSubject : CodeSubject :=
  code_subject "emmu-kv-branch-steal-table"
    sources: ["runtime/emmu-kv/branch-steal-table.ss" @@ "d6ee25e613c6b412ed1a164ec3823eff"]
    spec:    ("dev/proofs/quint/emmu_kv_branch_steal_table_lifecycle_spec.qnt" @@ "ba6cadd1a1d1fea193e97b1285ff2e59")
    oracle:  ("t/conformance/branch-steal-itf-conformance.ss" @@ "48fd40ab63abb4cfaa914a551a9c52a5")

def emmuKvBranchStealTableDigest : String :=
  "7a651b3267040b7141cf24c0827d7c79"

def emmuKvBranchStealTableProbes : List AdversarialProbe :=
  [ conformanceProbe "emmu-kv-branch-steal-table:itf-conformance",
    faultKillProbe "emmu-kv-branch-steal-table:non-vacuity-fault-kill" ]

def emmuKvBranchStealTableReceipt : RefutationReceipt :=
  code_bound_receipt emmuKvBranchStealTableSubject
    digest:       emmuKvBranchStealTableDigest
    observations: [ observedPass (conformanceProbe "emmu-kv-branch-steal-table:itf-conformance") emmuKvBranchStealTableDigest,
                    observedPass (faultKillProbe "emmu-kv-branch-steal-table:non-vacuity-fault-kill") emmuKvBranchStealTableDigest ]

def emmuKvBranchStealTableEntry : CodeBoundEntry :=
  { layerName := "emmu-kv-branch-steal-table"
    subject := emmuKvBranchStealTableSubject
    probes := emmuKvBranchStealTableProbes
    digest := emmuKvBranchStealTableDigest
    receipt := emmuKvBranchStealTableReceipt }

theorem emmuKvBranchStealTable_entry_admitted :
    emmuKvBranchStealTableEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "emmu-kv-branch-steal-table" ["CodeBoundRoot"]
    emmuKvBranchStealTableSubject emmuKvBranchStealTableProbes emmuKvBranchStealTableDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem emmuKvBranchStealTable_receipt_admitted :
    emmuKvBranchStealTableReceipt.admitted emmuKvBranchStealTableSubject emmuKvBranchStealTableDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted emmuKvBranchStealTableEntry emmuKvBranchStealTable_entry_admitted

theorem emmuKvBranchStealTable_subject_bound :
    emmuKvBranchStealTableSubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound emmuKvBranchStealTableEntry emmuKvBranchStealTable_entry_admitted

def emmuKvTierDramBankSubject : CodeSubject :=
  code_subject "emmu-kv-tier-dram-bank"
    sources: [
      "runtime/emmu-kv/tier-dram-bank.ss" @@ "38ad59a5ec5f170d4b15ec1597055a83",
      "std/lease/emmu-slab-arena.ss" @@ "630545a5b21a462064a04e23e4c78425",
      "std/lease/emmu-slab-storage.ss" @@ "489e1c2894753786b8e173590bd4579e"
    ]
    spec:    ("dev/proofs/quint/emmu_kv_tier_dram_bank_offload_restore_spec.qnt" @@ "56bc516ad4d3885cacfb9bd065a5110b")
    oracle:  ("t/conformance/tier-dram-bank-itf-conformance.ss" @@ "7371d860fdabe5311ef5a4e4e04dca46")

def emmuKvTierDramBankDigest : String :=
  "ff66b9fdde81a682e7d90ec5efc253f7"

def emmuKvTierDramBankProbes : List AdversarialProbe :=
  [ conformanceProbe "emmu-kv-tier-dram-bank:itf-conformance",
    faultKillProbe "emmu-kv-tier-dram-bank:non-vacuity-fault-kill",
    boundaryKillProbe "tier-dram-bank:unallocated-slab-fail-closed" ]

def emmuKvTierDramBankReceipt : RefutationReceipt :=
  code_bound_receipt emmuKvTierDramBankSubject
    digest:       emmuKvTierDramBankDigest
    observations: [ observedPass (conformanceProbe "emmu-kv-tier-dram-bank:itf-conformance") emmuKvTierDramBankDigest,
                    observedPass (faultKillProbe "emmu-kv-tier-dram-bank:non-vacuity-fault-kill") emmuKvTierDramBankDigest,
                    observedPass (boundaryKillProbe "tier-dram-bank:unallocated-slab-fail-closed") emmuKvTierDramBankDigest ]

def emmuKvTierDramBankEntry : CodeBoundEntry :=
  { layerName := "emmu-kv-tier-dram-bank"
    subject := emmuKvTierDramBankSubject
    probes := emmuKvTierDramBankProbes
    digest := emmuKvTierDramBankDigest
    receipt := emmuKvTierDramBankReceipt }

theorem emmuKvTierDramBank_entry_admitted :
    emmuKvTierDramBankEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "emmu-kv-tier-dram-bank" ["CodeBoundRoot"]
    emmuKvTierDramBankSubject emmuKvTierDramBankProbes emmuKvTierDramBankDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem emmuKvTierDramBank_receipt_admitted :
    emmuKvTierDramBankReceipt.admitted emmuKvTierDramBankSubject emmuKvTierDramBankDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted emmuKvTierDramBankEntry emmuKvTierDramBank_entry_admitted

theorem emmuKvTierDramBank_subject_bound :
    emmuKvTierDramBankSubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound emmuKvTierDramBankEntry emmuKvTierDramBank_entry_admitted

def emmuKvTierDiskStoreSubject : CodeSubject :=
  code_subject "emmu-kv-tier-disk-store"
    sources: [
      "runtime/emmu-kv/tier-disk-store.ss" @@ "0fd157889875644a061ce351bf389bba",
      "std/lease/emmu-slab-arena.ss" @@ "630545a5b21a462064a04e23e4c78425",
      "std/lease/emmu-slab-storage.ss" @@ "489e1c2894753786b8e173590bd4579e"
    ]
    spec:    ("dev/proofs/quint/emmu_kv_tier_disk_store_persistence_spec.qnt" @@ "4452f96e1f457ef03413be429ec6324d")
    oracle:  ("t/conformance/tier-disk-store-itf-conformance.ss" @@ "2e98877cad01ed3640e7785e78f73990")

def emmuKvTierDiskStoreDigest : String :=
  "8ad56c58e317c1c6e014d260b886fa86"

def emmuKvTierDiskStoreProbes : List AdversarialProbe :=
  [ conformanceProbe "emmu-kv-tier-disk-store:itf-conformance",
    faultKillProbe "emmu-kv-tier-disk-store:non-vacuity-fault-kill",
    faultKillProbe "tier-disk-store:inplace-corrupt-self-heal" ]

def emmuKvTierDiskStoreReceipt : RefutationReceipt :=
  code_bound_receipt emmuKvTierDiskStoreSubject
    digest:       emmuKvTierDiskStoreDigest
    observations: [ observedPass (conformanceProbe "emmu-kv-tier-disk-store:itf-conformance") emmuKvTierDiskStoreDigest,
                    observedPass (faultKillProbe "emmu-kv-tier-disk-store:non-vacuity-fault-kill") emmuKvTierDiskStoreDigest,
                    observedPass (faultKillProbe "tier-disk-store:inplace-corrupt-self-heal") emmuKvTierDiskStoreDigest ]

def emmuKvTierDiskStoreEntry : CodeBoundEntry :=
  { layerName := "emmu-kv-tier-disk-store"
    subject := emmuKvTierDiskStoreSubject
    probes := emmuKvTierDiskStoreProbes
    digest := emmuKvTierDiskStoreDigest
    receipt := emmuKvTierDiskStoreReceipt }

theorem emmuKvTierDiskStore_entry_admitted :
    emmuKvTierDiskStoreEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "emmu-kv-tier-disk-store" ["CodeBoundRoot"]
    emmuKvTierDiskStoreSubject emmuKvTierDiskStoreProbes emmuKvTierDiskStoreDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem emmuKvTierDiskStore_receipt_admitted :
    emmuKvTierDiskStoreReceipt.admitted emmuKvTierDiskStoreSubject emmuKvTierDiskStoreDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted emmuKvTierDiskStoreEntry emmuKvTierDiskStore_entry_admitted

theorem emmuKvTierDiskStore_subject_bound :
    emmuKvTierDiskStoreSubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound emmuKvTierDiskStoreEntry emmuKvTierDiskStore_entry_admitted

def emmuKvFabricSessionSubject : CodeSubject :=
  code_subject "emmu-kv-fabric-session"
    sources: [
      "std/lease/profile-bundle.ss" @@ "c6071c0e9b35206536a38f1eb92629bc",
      "runtime/emmu-kv/still-arena-ops.ss" @@ "68e0e8a4ce4d12537b86747c223ab5f3",
      "runtime/emmu-kv/container-lineage-ops.ss" @@ "cf98cee92f0b09bdbcefaff89981d70c",
      "runtime/emmu-kv/spec-memo-index.ss" @@ "7d6ce65f1038736c35618abe512f0141",
      "runtime/emmu-kv/epoch-continuation-ring.ss" @@ "e088dc134b23b1706266b083ce655948"
    ]
    spec:    ("dev/proofs/quint/emmu_kv_fabric_session_spec.qnt" @@ "0aa7235f162710bcc8bd7e7d4246dba4")
    oracle:  ("t/conformance/fabric-session-itf-conformance.ss" @@ "3f8fbe5e0e49424c5c18f87336577150")

def emmuKvFabricSessionDigest : String :=
  "f0ee420fb3ed439bb469c8364e220bda"

def emmuKvFabricSessionProbes : List AdversarialProbe :=
  [ conformanceProbe "emmu-kv-fabric-session:itf-conformance",
    faultKillProbe "emmu-kv-fabric-session:non-vacuity-fault-kill",
    concurrencyKillProbe "fabric-session:atomic-close-fence-barrier" ]

def emmuKvFabricSessionReceipt : RefutationReceipt :=
  code_bound_receipt emmuKvFabricSessionSubject
    digest:       emmuKvFabricSessionDigest
    observations: [ observedPass (conformanceProbe "emmu-kv-fabric-session:itf-conformance") emmuKvFabricSessionDigest,
                    observedPass (faultKillProbe "emmu-kv-fabric-session:non-vacuity-fault-kill") emmuKvFabricSessionDigest,
                    observedPass (concurrencyKillProbe "fabric-session:atomic-close-fence-barrier") emmuKvFabricSessionDigest ]

def emmuKvFabricSessionEntry : CodeBoundEntry :=
  { layerName := "emmu-kv-fabric-session"
    subject := emmuKvFabricSessionSubject
    probes := emmuKvFabricSessionProbes
    digest := emmuKvFabricSessionDigest
    receipt := emmuKvFabricSessionReceipt }

theorem emmuKvFabricSession_entry_admitted :
    emmuKvFabricSessionEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "emmu-kv-fabric-session" ["CodeBoundRoot"]
    emmuKvFabricSessionSubject emmuKvFabricSessionProbes emmuKvFabricSessionDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem emmuKvFabricSession_receipt_admitted :
    emmuKvFabricSessionReceipt.admitted emmuKvFabricSessionSubject emmuKvFabricSessionDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted emmuKvFabricSessionEntry emmuKvFabricSession_entry_admitted

theorem emmuKvFabricSession_subject_bound :
    emmuKvFabricSessionSubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound emmuKvFabricSessionEntry emmuKvFabricSession_entry_admitted

def actorDataPlaneLifecycleSubject : CodeSubject :=
  code_subject "actor-data-plane-lifecycle"
    sources: [
      "runtime/emmu-kv/features/pd-slab-stage/stage.ss" @@ "2365d32c33f8ed3bcbd828267fe1d1d3",
      "runtime/concurrency/features/adaptive-actor-supervisor/supervisor.ss" @@ "d7223f94b9affed26403cfc366744b4e"
    ]
    spec:    ("dev/proofs/quint/actor_data_plane_lifecycle_spec.qnt" @@ "181e3fd2491edf48021e4b5c1a575250")
    oracle:  ("t/conformance/actor-data-plane-lifecycle-itf-conformance.ss" @@ "f52d1196c0f549c73e96fddaab2148f6")

def actorDataPlaneLifecycleDigest : String :=
  "9e0e2ce2961e80501f0df3063e37e9e8"

def actorDataPlaneLifecycleProbes : List AdversarialProbe :=
  [ conformanceProbe "actor-data-plane-lifecycle:itf-conformance",
    faultKillProbe "actor-data-plane-lifecycle:non-vacuity-fault-kill",
    concurrencyKillProbe "pd-slab-stage:no-closed-ct-zombie-after-purge" ]

def actorDataPlaneLifecycleReceipt : RefutationReceipt :=
  code_bound_receipt actorDataPlaneLifecycleSubject
    digest:       actorDataPlaneLifecycleDigest
    observations: [ observedPass (conformanceProbe "actor-data-plane-lifecycle:itf-conformance") actorDataPlaneLifecycleDigest,
                    observedPass (faultKillProbe "actor-data-plane-lifecycle:non-vacuity-fault-kill") actorDataPlaneLifecycleDigest,
                    observedPass (concurrencyKillProbe "pd-slab-stage:no-closed-ct-zombie-after-purge") actorDataPlaneLifecycleDigest ]

def actorDataPlaneLifecycleEntry : CodeBoundEntry :=
  { layerName := "actor-data-plane-lifecycle"
    subject := actorDataPlaneLifecycleSubject
    probes := actorDataPlaneLifecycleProbes
    digest := actorDataPlaneLifecycleDigest
    receipt := actorDataPlaneLifecycleReceipt }

theorem actorDataPlaneLifecycle_entry_admitted :
    actorDataPlaneLifecycleEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "actor-data-plane-lifecycle" ["CodeBoundRoot"]
    actorDataPlaneLifecycleSubject actorDataPlaneLifecycleProbes actorDataPlaneLifecycleDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem actorDataPlaneLifecycle_receipt_admitted :
    actorDataPlaneLifecycleReceipt.admitted actorDataPlaneLifecycleSubject actorDataPlaneLifecycleDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted actorDataPlaneLifecycleEntry actorDataPlaneLifecycle_entry_admitted

theorem actorDataPlaneLifecycle_subject_bound :
    actorDataPlaneLifecycleSubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound actorDataPlaneLifecycleEntry actorDataPlaneLifecycle_entry_admitted

def clusterRouterEppLifecycleSubject : CodeSubject :=
  code_subject "cluster-router-epp-lifecycle"
    sources: [
      "server/idwr-mesh/cluster-router-epp-state.ss" @@ "6603e10b8b160abc141a9c7f9a49e9ec",
      "server/idwr-mesh/cluster-router-epp-scoring.ss" @@ "af0c7a6c666a3ad270729de43c36ff80"
    ]
    spec:    ("dev/proofs/quint/cluster_router_epp_sync_lifecycle_spec.qnt" @@ "f217d0c96ef6e2148f1d95efac6fa947")
    oracle:  ("t/conformance/cluster-router-epp-itf-conformance.ss" @@ "5db1651d20cbcb24cd8c832bc6f53174")

def clusterRouterEppLifecycleDigest : String :=
  "d5ee3b179a3e0776a1da623bb94978bb"

def clusterRouterEppLifecycleProbes : List AdversarialProbe :=
  [ conformanceProbe "cluster-router-epp-lifecycle:itf-conformance",
    faultKillProbe "cluster-router-epp-lifecycle:non-vacuity-fault-kill",
    concurrencyKillProbe "cluster-router-epp:cas-exact-once-start-stop-race",
    boundaryKillProbe "cluster-router-epp:owner-fifo-reinsert-and-bounded-compaction" ]

def clusterRouterEppLifecycleReceipt : RefutationReceipt :=
  code_bound_receipt clusterRouterEppLifecycleSubject
    digest:       clusterRouterEppLifecycleDigest
    observations: [ observedPass (conformanceProbe "cluster-router-epp-lifecycle:itf-conformance") clusterRouterEppLifecycleDigest,
                    observedPass (faultKillProbe "cluster-router-epp-lifecycle:non-vacuity-fault-kill") clusterRouterEppLifecycleDigest,
                    observedPass (concurrencyKillProbe "cluster-router-epp:cas-exact-once-start-stop-race") clusterRouterEppLifecycleDigest,
                    observedPass (boundaryKillProbe "cluster-router-epp:owner-fifo-reinsert-and-bounded-compaction") clusterRouterEppLifecycleDigest ]

def clusterRouterEppLifecycleEntry : CodeBoundEntry :=
  { layerName := "cluster-router-epp-lifecycle"
    subject := clusterRouterEppLifecycleSubject
    probes := clusterRouterEppLifecycleProbes
    digest := clusterRouterEppLifecycleDigest
    receipt := clusterRouterEppLifecycleReceipt }

theorem clusterRouterEppLifecycle_entry_admitted :
    clusterRouterEppLifecycleEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "cluster-router-epp-lifecycle" ["CodeBoundRoot"]
    clusterRouterEppLifecycleSubject clusterRouterEppLifecycleProbes clusterRouterEppLifecycleDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem clusterRouterEppLifecycle_receipt_admitted :
    clusterRouterEppLifecycleReceipt.admitted clusterRouterEppLifecycleSubject clusterRouterEppLifecycleDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted clusterRouterEppLifecycleEntry clusterRouterEppLifecycle_entry_admitted

theorem clusterRouterEppLifecycle_subject_bound :
    clusterRouterEppLifecycleSubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound clusterRouterEppLifecycleEntry clusterRouterEppLifecycle_entry_admitted

def byzantineEpistemicMeshSubject : CodeSubject :=
  code_subject "byzantine-epistemic-mesh"
    sources: ["std/algorithms/byzantine-epistemic-mesh.ss" @@ "7966da0b8d1dc017786c627a32afcc3f"]
    spec:    ("dev/proofs/quint/byzantine_proof_carrying_epistemic_mesh_spec.qnt" @@ "42b44d1a8cf5f54d412313bef0215ee0")
    oracle:  ("t/conformance/byzantine-epistemic-mesh-itf-conformance.ss" @@ "4f8a6d6937837560da2a63a9ac9d94e9")

def byzantineEpistemicMeshDigest : String :=
  "1e688e64c6a75cfe5281a348e77b13dc"

def byzantineEpistemicMeshProbes : List AdversarialProbe :=
  [ conformanceProbe "byzantine-epistemic-mesh:itf-conformance",
    faultKillProbe "byzantine-epistemic-mesh:non-vacuity-fault-kill",
    concurrencyKillProbe "byzantine-mesh:concurrent-revoke-vs-crdt-join-epoch-fence",
    boundaryKillProbe "byzantine-mesh:epoch-ceiling-saturation-and-pow2-guard" ]

def byzantineEpistemicMeshReceipt : RefutationReceipt :=
  code_bound_receipt byzantineEpistemicMeshSubject
    digest:       byzantineEpistemicMeshDigest
    observations: [ observedPass (conformanceProbe "byzantine-epistemic-mesh:itf-conformance") byzantineEpistemicMeshDigest,
                    observedPass (faultKillProbe "byzantine-epistemic-mesh:non-vacuity-fault-kill") byzantineEpistemicMeshDigest,
                    observedPass (concurrencyKillProbe "byzantine-mesh:concurrent-revoke-vs-crdt-join-epoch-fence") byzantineEpistemicMeshDigest,
                    observedPass (boundaryKillProbe "byzantine-mesh:epoch-ceiling-saturation-and-pow2-guard") byzantineEpistemicMeshDigest ]

def byzantineEpistemicMeshEntry : CodeBoundEntry :=
  { layerName := "byzantine-epistemic-mesh"
    subject := byzantineEpistemicMeshSubject
    probes := byzantineEpistemicMeshProbes
    digest := byzantineEpistemicMeshDigest
    receipt := byzantineEpistemicMeshReceipt }

theorem byzantineEpistemicMesh_entry_admitted :
    byzantineEpistemicMeshEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "byzantine-epistemic-mesh" ["CodeBoundRoot"]
    byzantineEpistemicMeshSubject byzantineEpistemicMeshProbes byzantineEpistemicMeshDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem byzantineEpistemicMesh_receipt_admitted :
    byzantineEpistemicMeshReceipt.admitted byzantineEpistemicMeshSubject byzantineEpistemicMeshDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted byzantineEpistemicMeshEntry byzantineEpistemicMesh_entry_admitted

theorem byzantineEpistemicMesh_subject_bound :
    byzantineEpistemicMeshSubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound byzantineEpistemicMeshEntry byzantineEpistemicMesh_entry_admitted

def lockfreeTopicAndAffinityDirectorySubject : CodeSubject :=
  code_subject "lockfree-topic-and-affinity-directory"
    sources: ["runtime/concurrency/topic-directory.ss" @@ "9a871578ded44c23c3b1bb976595970a"]
    spec:    ("dev/proofs/quint/lockfree_engine_index_and_topic_directory_spec.qnt" @@ "42b462886d7ed8f188b9d28323e3b2a9")
    oracle:  ("t/conformance/topic-directory-itf-conformance.ss" @@ "0aff12ba54ca846caa07158f954ea172")

def lockfreeTopicAndAffinityDirectoryDigest : String :=
  "6feb01f45982522dc8406a7f1ccdb0e3"

def lockfreeTopicAndAffinityDirectoryProbes : List AdversarialProbe :=
  [ conformanceProbe "lockfree-topic-and-affinity-directory:itf-conformance",
    faultKillProbe "lockfree-topic-and-affinity-directory:non-vacuity-fault-kill",
    concurrencyKillProbe "topic-directory:concurrent-affinity-put-evict-epoch-fence",
    boundaryKillProbe "topic-directory:opaque-node-fanout-and-expert-bitmap-affinity" ]

def lockfreeTopicAndAffinityDirectoryReceipt : RefutationReceipt :=
  code_bound_receipt lockfreeTopicAndAffinityDirectorySubject
    digest:       lockfreeTopicAndAffinityDirectoryDigest
    observations: [ observedPass (conformanceProbe "lockfree-topic-and-affinity-directory:itf-conformance") lockfreeTopicAndAffinityDirectoryDigest,
                    observedPass (faultKillProbe "lockfree-topic-and-affinity-directory:non-vacuity-fault-kill") lockfreeTopicAndAffinityDirectoryDigest,
                    observedPass (concurrencyKillProbe "topic-directory:concurrent-affinity-put-evict-epoch-fence") lockfreeTopicAndAffinityDirectoryDigest,
                    observedPass (boundaryKillProbe "topic-directory:opaque-node-fanout-and-expert-bitmap-affinity") lockfreeTopicAndAffinityDirectoryDigest ]

def lockfreeTopicAndAffinityDirectoryEntry : CodeBoundEntry :=
  { layerName := "lockfree-topic-and-affinity-directory"
    subject := lockfreeTopicAndAffinityDirectorySubject
    probes := lockfreeTopicAndAffinityDirectoryProbes
    digest := lockfreeTopicAndAffinityDirectoryDigest
    receipt := lockfreeTopicAndAffinityDirectoryReceipt }

theorem lockfreeTopicAndAffinityDirectory_entry_admitted :
    lockfreeTopicAndAffinityDirectoryEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "lockfree-topic-and-affinity-directory" ["CodeBoundRoot"]
    lockfreeTopicAndAffinityDirectorySubject lockfreeTopicAndAffinityDirectoryProbes lockfreeTopicAndAffinityDirectoryDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem lockfreeTopicAndAffinityDirectory_receipt_admitted :
    lockfreeTopicAndAffinityDirectoryReceipt.admitted lockfreeTopicAndAffinityDirectorySubject lockfreeTopicAndAffinityDirectoryDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted lockfreeTopicAndAffinityDirectoryEntry lockfreeTopicAndAffinityDirectory_entry_admitted

theorem lockfreeTopicAndAffinityDirectory_subject_bound :
    lockfreeTopicAndAffinityDirectorySubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound lockfreeTopicAndAffinityDirectoryEntry lockfreeTopicAndAffinityDirectory_entry_admitted

def clusterTrafficGovernanceSyncSubject : CodeSubject :=
  code_subject "cluster-traffic-governance-sync"
    sources: ["server/idwr-mesh/cluster-traffic-governance-state.ss" @@ "8720bd9a572417f9d22c6069abd2d8a0"]
    spec:    ("dev/proofs/quint/cluster_traffic_governance_sync_spec.qnt" @@ "7549822f562184b5fc88c96fcf70123b")
    oracle:  ("t/conformance/cluster-traffic-governance-itf-conformance.ss" @@ "75b2a77ee5d527337a039a11f2926fbc")

def clusterTrafficGovernanceSyncDigest : String :=
  "5610d86d20a2409b3cff91fc0b4b54c7"

def clusterTrafficGovernanceSyncProbes : List AdversarialProbe :=
  [ conformanceProbe "cluster-traffic-governance-sync:itf-conformance",
    faultKillProbe "cluster-traffic-governance-sync:non-vacuity-fault-kill",
    boundaryKillProbe "cluster-traffic-governance:canary-weight-clamp-and-lossless-reclaim",
    concurrencyKillProbe "cluster-traffic-governance:concurrent-proto-clamp-vs-admit-and-snapshot" ]

def clusterTrafficGovernanceSyncReceipt : RefutationReceipt :=
  code_bound_receipt clusterTrafficGovernanceSyncSubject
    digest:       clusterTrafficGovernanceSyncDigest
    observations: [ observedPass (conformanceProbe "cluster-traffic-governance-sync:itf-conformance") clusterTrafficGovernanceSyncDigest,
                    observedPass (faultKillProbe "cluster-traffic-governance-sync:non-vacuity-fault-kill") clusterTrafficGovernanceSyncDigest,
                    observedPass (boundaryKillProbe "cluster-traffic-governance:canary-weight-clamp-and-lossless-reclaim") clusterTrafficGovernanceSyncDigest,
                    observedPass (concurrencyKillProbe "cluster-traffic-governance:concurrent-proto-clamp-vs-admit-and-snapshot") clusterTrafficGovernanceSyncDigest ]

def clusterTrafficGovernanceSyncEntry : CodeBoundEntry :=
  { layerName := "cluster-traffic-governance-sync"
    subject := clusterTrafficGovernanceSyncSubject
    probes := clusterTrafficGovernanceSyncProbes
    digest := clusterTrafficGovernanceSyncDigest
    receipt := clusterTrafficGovernanceSyncReceipt }

theorem clusterTrafficGovernanceSync_entry_admitted :
    clusterTrafficGovernanceSyncEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "cluster-traffic-governance-sync" ["CodeBoundRoot"]
    clusterTrafficGovernanceSyncSubject clusterTrafficGovernanceSyncProbes clusterTrafficGovernanceSyncDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem clusterTrafficGovernanceSync_receipt_admitted :
    clusterTrafficGovernanceSyncReceipt.admitted clusterTrafficGovernanceSyncSubject clusterTrafficGovernanceSyncDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted clusterTrafficGovernanceSyncEntry clusterTrafficGovernanceSync_entry_admitted

theorem clusterTrafficGovernanceSync_subject_bound :
    clusterTrafficGovernanceSyncSubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound clusterTrafficGovernanceSyncEntry clusterTrafficGovernanceSync_entry_admitted

def epistemicDecisionCollapseSubject : CodeSubject :=
  code_subject "epistemic-decision-collapse"
    sources: ["std/algorithms/epistemic-decision-collapse.ss" @@ "3b7eacebb98980fba3c9b3b66f5a62a7"]
    spec:    ("dev/proofs/quint/epistemic_decision_collapse_spec.qnt" @@ "f3a0a469f09962408ff21820057fe879")
    oracle:  ("t/conformance/epistemic-decision-collapse-itf-conformance.ss" @@ "c4e8bd1ead19b0d305843dcbb3ecfc5c")

def epistemicDecisionCollapseDigest : String :=
  "1c9c368758f7f0bc65025feb6782ef09"

def epistemicDecisionCollapseProbes : List AdversarialProbe :=
  [ conformanceProbe "epistemic-decision-collapse:itf-conformance",
    faultKillProbe "epistemic-decision-collapse:non-vacuity-fault-kill",
    concurrencyKillProbe "epistemic-decision-collapse:concurrent-commit-fact-change-vs-lookup-fast",
    boundaryKillProbe "epistemic-decision-collapse:pow2-guard-negative-winner-and-bit-epoch" ]

def epistemicDecisionCollapseReceipt : RefutationReceipt :=
  code_bound_receipt epistemicDecisionCollapseSubject
    digest:       epistemicDecisionCollapseDigest
    observations: [ observedPass (conformanceProbe "epistemic-decision-collapse:itf-conformance") epistemicDecisionCollapseDigest,
                    observedPass (faultKillProbe "epistemic-decision-collapse:non-vacuity-fault-kill") epistemicDecisionCollapseDigest,
                    observedPass (concurrencyKillProbe "epistemic-decision-collapse:concurrent-commit-fact-change-vs-lookup-fast") epistemicDecisionCollapseDigest,
                    observedPass (boundaryKillProbe "epistemic-decision-collapse:pow2-guard-negative-winner-and-bit-epoch") epistemicDecisionCollapseDigest ]

def epistemicDecisionCollapseEntry : CodeBoundEntry :=
  { layerName := "epistemic-decision-collapse"
    subject := epistemicDecisionCollapseSubject
    probes := epistemicDecisionCollapseProbes
    digest := epistemicDecisionCollapseDigest
    receipt := epistemicDecisionCollapseReceipt }

theorem epistemicDecisionCollapse_entry_admitted :
    epistemicDecisionCollapseEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "epistemic-decision-collapse" ["CodeBoundRoot"]
    epistemicDecisionCollapseSubject epistemicDecisionCollapseProbes epistemicDecisionCollapseDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem epistemicDecisionCollapse_receipt_admitted :
    epistemicDecisionCollapseReceipt.admitted epistemicDecisionCollapseSubject epistemicDecisionCollapseDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted epistemicDecisionCollapseEntry epistemicDecisionCollapse_entry_admitted

theorem epistemicDecisionCollapse_subject_bound :
    epistemicDecisionCollapseSubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound epistemicDecisionCollapseEntry epistemicDecisionCollapse_entry_admitted

def cartridgeRevocationCoherencySubject : CodeSubject :=
  code_subject "cartridge-revocation-coherency"
    sources: [
      "std/algorithms/proof-carrying-skill-cartridge.ss" @@ "4a80bb128112bb107a36c4ddb8dfa59a",
      "std/algorithms/epistemic-decision-collapse.ss" @@ "3b7eacebb98980fba3c9b3b66f5a62a7"
    ]
    spec:    ("dev/proofs/quint/cartridge_revocation_coherency_spec.qnt" @@ "8d284d07cac86130954beb52b82a8561")
    oracle:  ("t/conformance/cartridge-revocation-coherency-itf-conformance.ss" @@ "95282c6993bbbf3111f6e444c0fe8584")

def cartridgeRevocationCoherencyDigest : String :=
  "c35930c9965b922114438ae0d55d26f3"

def cartridgeRevocationCoherencyProbes : List AdversarialProbe :=
  [ conformanceProbe "cartridge-revocation-coherency:itf-conformance",
    faultKillProbe "cartridge-revocation-coherency:non-vacuity-fault-kill",
    concurrencyKillProbe "cartridge-revocation-coherency:concurrent-revoke-vs-seed-and-lookup",
    boundaryKillProbe "cartridge-revocation-coherency:negative-ns-reject-and-pow2-guard" ]

def cartridgeRevocationCoherencyReceipt : RefutationReceipt :=
  code_bound_receipt cartridgeRevocationCoherencySubject
    digest:       cartridgeRevocationCoherencyDigest
    observations: [ observedPass (conformanceProbe "cartridge-revocation-coherency:itf-conformance") cartridgeRevocationCoherencyDigest,
                    observedPass (faultKillProbe "cartridge-revocation-coherency:non-vacuity-fault-kill") cartridgeRevocationCoherencyDigest,
                    observedPass (concurrencyKillProbe "cartridge-revocation-coherency:concurrent-revoke-vs-seed-and-lookup") cartridgeRevocationCoherencyDigest,
                    observedPass (boundaryKillProbe "cartridge-revocation-coherency:negative-ns-reject-and-pow2-guard") cartridgeRevocationCoherencyDigest ]

def cartridgeRevocationCoherencyEntry : CodeBoundEntry :=
  { layerName := "cartridge-revocation-coherency"
    subject := cartridgeRevocationCoherencySubject
    probes := cartridgeRevocationCoherencyProbes
    digest := cartridgeRevocationCoherencyDigest
    receipt := cartridgeRevocationCoherencyReceipt }

theorem cartridgeRevocationCoherency_entry_admitted :
    cartridgeRevocationCoherencyEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "cartridge-revocation-coherency" ["CodeBoundRoot"]
    cartridgeRevocationCoherencySubject cartridgeRevocationCoherencyProbes cartridgeRevocationCoherencyDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem cartridgeRevocationCoherency_receipt_admitted :
    cartridgeRevocationCoherencyReceipt.admitted cartridgeRevocationCoherencySubject cartridgeRevocationCoherencyDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted cartridgeRevocationCoherencyEntry cartridgeRevocationCoherency_entry_admitted

theorem cartridgeRevocationCoherency_subject_bound :
    cartridgeRevocationCoherencySubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound cartridgeRevocationCoherencyEntry cartridgeRevocationCoherency_entry_admitted

def counterfactualCausalRefutationSubject : CodeSubject :=
  code_subject "counterfactual-causal-refutation"
    sources: ["std/algorithms/counterfactual-causal-refutation.ss" @@ "7acbfb64afa72fdbbda8e5417743aa87"]
    spec:    ("dev/proofs/quint/counterfactual_causal_refutation_spec.qnt" @@ "7fb50402e895a40409357f1b4aaaa248")
    oracle:  ("t/conformance/counterfactual-causal-refutation-itf-conformance.ss" @@ "86c3417fad0963ee29a6ec91ac72a144")

def counterfactualCausalRefutationDigest : String :=
  "affe807dff52ca1127ddb40a2c7926db"

def counterfactualCausalRefutationProbes : List AdversarialProbe :=
  [ conformanceProbe "counterfactual-causal-refutation:itf-conformance",
    faultKillProbe "counterfactual-causal-refutation:non-vacuity-fault-kill",
    concurrencyKillProbe "counterfactual-causal-refutation:concurrent-seqlock-safe-and-gate-stress",
    boundaryKillProbe "counterfactual-causal-refutation:cost-dominance-clamp-and-censorship-defense" ]

def counterfactualCausalRefutationReceipt : RefutationReceipt :=
  code_bound_receipt counterfactualCausalRefutationSubject
    digest:       counterfactualCausalRefutationDigest
    observations: [ observedPass (conformanceProbe "counterfactual-causal-refutation:itf-conformance") counterfactualCausalRefutationDigest,
                    observedPass (faultKillProbe "counterfactual-causal-refutation:non-vacuity-fault-kill") counterfactualCausalRefutationDigest,
                    observedPass (concurrencyKillProbe "counterfactual-causal-refutation:concurrent-seqlock-safe-and-gate-stress") counterfactualCausalRefutationDigest,
                    observedPass (boundaryKillProbe "counterfactual-causal-refutation:cost-dominance-clamp-and-censorship-defense") counterfactualCausalRefutationDigest ]

def counterfactualCausalRefutationEntry : CodeBoundEntry :=
  { layerName := "counterfactual-causal-refutation"
    subject := counterfactualCausalRefutationSubject
    probes := counterfactualCausalRefutationProbes
    digest := counterfactualCausalRefutationDigest
    receipt := counterfactualCausalRefutationReceipt }

theorem counterfactualCausalRefutation_entry_admitted :
    counterfactualCausalRefutationEntry.admitted = true :=
  CodeBoundEntry.admitted_of_observedPass_map
    "counterfactual-causal-refutation" ["CodeBoundRoot"]
    counterfactualCausalRefutationSubject counterfactualCausalRefutationProbes counterfactualCausalRefutationDigest []
    (by decide) (by decide) (by decide) (by decide)

theorem counterfactualCausalRefutation_receipt_admitted :
    counterfactualCausalRefutationReceipt.admitted counterfactualCausalRefutationSubject counterfactualCausalRefutationDigest = true :=
  CodeBoundEntry.admitted_implies_receipt_admitted counterfactualCausalRefutationEntry counterfactualCausalRefutation_entry_admitted

theorem counterfactualCausalRefutation_subject_bound :
    counterfactualCausalRefutationSubject.boundToRealCode = true :=
  CodeBoundEntry.admitted_implies_subject_bound counterfactualCausalRefutationEntry counterfactualCausalRefutation_entry_admitted
def allLiveSubjects : List CodeSubject :=
  [ turnQuiescentConfigGovernorSubject, bankedGdnPoolAndSafeQuotientSubject, emmuKvBranchStealTableSubject, emmuKvTierDramBankSubject, emmuKvTierDiskStoreSubject, emmuKvFabricSessionSubject, actorDataPlaneLifecycleSubject, clusterRouterEppLifecycleSubject, byzantineEpistemicMeshSubject, lockfreeTopicAndAffinityDirectorySubject, clusterTrafficGovernanceSyncSubject, epistemicDecisionCollapseSubject, cartridgeRevocationCoherencySubject, counterfactualCausalRefutationSubject ]

def allLiveEntries : List CodeBoundEntry :=
  [ turnQuiescentConfigGovernorEntry, bankedGdnPoolAndSafeQuotientEntry, emmuKvBranchStealTableEntry, emmuKvTierDramBankEntry, emmuKvTierDiskStoreEntry, emmuKvFabricSessionEntry, actorDataPlaneLifecycleEntry, clusterRouterEppLifecycleEntry, byzantineEpistemicMeshEntry, lockfreeTopicAndAffinityDirectoryEntry, clusterTrafficGovernanceSyncEntry, epistemicDecisionCollapseEntry, cartridgeRevocationCoherencyEntry, counterfactualCausalRefutationEntry ]

theorem all_live_subjects_bound :
    allLiveSubjects.all CodeSubject.boundToRealCode = true := by
  simp [allLiveSubjects, turnQuiescentConfigGovernor_subject_bound, bankedGdnPoolAndSafeQuotient_subject_bound, emmuKvBranchStealTable_subject_bound, emmuKvTierDramBank_subject_bound, emmuKvTierDiskStore_subject_bound, emmuKvFabricSession_subject_bound, actorDataPlaneLifecycle_subject_bound, clusterRouterEppLifecycle_subject_bound, byzantineEpistemicMesh_subject_bound, lockfreeTopicAndAffinityDirectory_subject_bound, clusterTrafficGovernanceSync_subject_bound, epistemicDecisionCollapse_subject_bound, cartridgeRevocationCoherency_subject_bound, counterfactualCausalRefutation_subject_bound]

theorem all_live_entries_admitted :
    allLiveEntries.all CodeBoundEntry.admitted = true := by
  simp [allLiveEntries, turnQuiescentConfigGovernor_entry_admitted, bankedGdnPoolAndSafeQuotient_entry_admitted, emmuKvBranchStealTable_entry_admitted, emmuKvTierDramBank_entry_admitted, emmuKvTierDiskStore_entry_admitted, emmuKvFabricSession_entry_admitted, actorDataPlaneLifecycle_entry_admitted, clusterRouterEppLifecycle_entry_admitted, byzantineEpistemicMesh_entry_admitted, lockfreeTopicAndAffinityDirectory_entry_admitted, clusterTrafficGovernanceSync_entry_admitted, epistemicDecisionCollapse_entry_admitted, cartridgeRevocationCoherency_entry_admitted, counterfactualCausalRefutation_entry_admitted]

end Kontinuum.LiveRefutationReceipts
