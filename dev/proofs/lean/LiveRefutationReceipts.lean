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
    oracle:  ("t/conformance/banked-gdn-quotient-itf-conformance.ss" @@ "dcc7cd79d63ffda29bb8f1f2415830cb")

def bankedGdnPoolAndSafeQuotientDigest : String :=
  "5f88ea86b6b524d217c78417dcbc0022"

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
    oracle:  ("t/conformance/branch-steal-itf-conformance.ss" @@ "c0ff2ba2c1ef33d6b25d0bb59e736574")

def emmuKvBranchStealTableDigest : String :=
  "76aa159a1806fff652bb061a5552e28e"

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
      "runtime/emmu-kv/tier-dram-bank.ss" @@ "d20ed290f7f0f2e01107a8ce866e925a",
      "std/lease/emmu-slab-arena.ss" @@ "bc5ad87cc5a924bcfed99fe0b2fff1b6",
      "std/lease/emmu-slab-storage.ss" @@ "45a933f37fda92fdb8c7919bf1b56f20"
    ]
    spec:    ("dev/proofs/quint/emmu_kv_tier_dram_bank_offload_restore_spec.qnt" @@ "56bc516ad4d3885cacfb9bd065a5110b")
    oracle:  ("t/conformance/tier-dram-bank-itf-conformance.ss" @@ "7371d860fdabe5311ef5a4e4e04dca46")

def emmuKvTierDramBankDigest : String :=
  "dd930981888fa80b6e118d14333d1c24"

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
      "std/lease/emmu-slab-arena.ss" @@ "bc5ad87cc5a924bcfed99fe0b2fff1b6",
      "std/lease/emmu-slab-storage.ss" @@ "45a933f37fda92fdb8c7919bf1b56f20"
    ]
    spec:    ("dev/proofs/quint/emmu_kv_tier_disk_store_persistence_spec.qnt" @@ "4452f96e1f457ef03413be429ec6324d")
    oracle:  ("t/conformance/tier-disk-store-itf-conformance.ss" @@ "294b27f4d38671e931a48739a557f83b")

def emmuKvTierDiskStoreDigest : String :=
  "92c9d01cbc13d2bfc2b74528cdbeb5b7"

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
      "runtime/emmu-kv/spec-memo-index.ss" @@ "6ee946afa0674abe6e611e53127c957b",
      "runtime/emmu-kv/epoch-continuation-ring.ss" @@ "6993067420c49dbfb1b9cb431c2127b4"
    ]
    spec:    ("dev/proofs/quint/emmu_kv_fabric_session_spec.qnt" @@ "0aa7235f162710bcc8bd7e7d4246dba4")
    oracle:  ("t/conformance/fabric-session-itf-conformance.ss" @@ "5f3bb564c0c3e8e2c21ff02c6b003172")

def emmuKvFabricSessionDigest : String :=
  "b2eeeafc39d0d7d457a269114671ce43"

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
    oracle:  ("t/conformance/actor-data-plane-lifecycle-itf-conformance.ss" @@ "bc7183e6a1fc75f03daed82e77173743")

def actorDataPlaneLifecycleDigest : String :=
  "30d056085a2129f6e68edae0d24c9b22"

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
      "server/idwr-mesh/cluster-router-epp-scoring.ss" @@ "2adc5125936835cd6b427a99fa5b3ffe"
    ]
    spec:    ("dev/proofs/quint/cluster_router_epp_sync_lifecycle_spec.qnt" @@ "f217d0c96ef6e2148f1d95efac6fa947")
    oracle:  ("t/conformance/cluster-router-epp-itf-conformance.ss" @@ "9aa59de4f6fd393c1dae0b1051a0f92b")

def clusterRouterEppLifecycleDigest : String :=
  "86fd9f7760fc63999c873b296af18924"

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
def allLiveSubjects : List CodeSubject :=
  [ turnQuiescentConfigGovernorSubject, bankedGdnPoolAndSafeQuotientSubject, emmuKvBranchStealTableSubject, emmuKvTierDramBankSubject, emmuKvTierDiskStoreSubject, emmuKvFabricSessionSubject, actorDataPlaneLifecycleSubject, clusterRouterEppLifecycleSubject ]

def allLiveEntries : List CodeBoundEntry :=
  [ turnQuiescentConfigGovernorEntry, bankedGdnPoolAndSafeQuotientEntry, emmuKvBranchStealTableEntry, emmuKvTierDramBankEntry, emmuKvTierDiskStoreEntry, emmuKvFabricSessionEntry, actorDataPlaneLifecycleEntry, clusterRouterEppLifecycleEntry ]

theorem all_live_subjects_bound :
    allLiveSubjects.all CodeSubject.boundToRealCode = true := by
  simp [allLiveSubjects, turnQuiescentConfigGovernor_subject_bound, bankedGdnPoolAndSafeQuotient_subject_bound, emmuKvBranchStealTable_subject_bound, emmuKvTierDramBank_subject_bound, emmuKvTierDiskStore_subject_bound, emmuKvFabricSession_subject_bound, actorDataPlaneLifecycle_subject_bound, clusterRouterEppLifecycle_subject_bound]

theorem all_live_entries_admitted :
    allLiveEntries.all CodeBoundEntry.admitted = true := by
  simp [allLiveEntries, turnQuiescentConfigGovernor_entry_admitted, bankedGdnPoolAndSafeQuotient_entry_admitted, emmuKvBranchStealTable_entry_admitted, emmuKvTierDramBank_entry_admitted, emmuKvTierDiskStore_entry_admitted, emmuKvFabricSession_entry_admitted, actorDataPlaneLifecycle_entry_admitted, clusterRouterEppLifecycle_entry_admitted]

end Kontinuum.LiveRefutationReceipts
