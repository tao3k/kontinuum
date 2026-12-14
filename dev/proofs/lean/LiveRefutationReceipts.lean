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

theorem turnQuiescentConfigGovernor_receipt_admitted :
    turnQuiescentConfigGovernorReceipt.admitted turnQuiescentConfigGovernorSubject turnQuiescentConfigGovernorDigest = true := by
  decide

def turnQuiescentConfigGovernorEntry : CodeBoundEntry :=
  { layerName := "turn-quiescent-config-governor"
    subject := turnQuiescentConfigGovernorSubject
    probes := turnQuiescentConfigGovernorProbes
    digest := turnQuiescentConfigGovernorDigest
    receipt := turnQuiescentConfigGovernorReceipt }

def bankedGdnPoolAndSafeQuotientSubject : CodeSubject :=
  code_subject "banked-gdn-pool-and-safe-quotient"
    sources: [
      "runtime/decode/banked-gdn-pool.ss" @@ "327cfda5efc475ad86b940aab50c48aa",
      "runtime/decode/canonical-quotient-verifier.ss" @@ "ea331a081220589e10445830e5d289b0"
    ]
    spec:    ("dev/proofs/quint/shannon-entropy-bpat/banked_gdn_pool_and_safe_quotient_spec.qnt" @@ "e1ddc74716798dbba1ec4d40170fc038")
    oracle:  ("t/conformance/banked-gdn-quotient-itf-conformance.ss" @@ "882b24421017676216688376d0371272")

def bankedGdnPoolAndSafeQuotientDigest : String :=
  "c3b11e5cddab68f7243e9f42642ac805"

def bankedGdnPoolAndSafeQuotientProbes : List AdversarialProbe :=
  [ conformanceProbe "banked-gdn-pool-and-safe-quotient:itf-conformance",
    faultKillProbe "banked-gdn-pool-and-safe-quotient:non-vacuity-fault-kill" ]

def bankedGdnPoolAndSafeQuotientReceipt : RefutationReceipt :=
  code_bound_receipt bankedGdnPoolAndSafeQuotientSubject
    digest:       bankedGdnPoolAndSafeQuotientDigest
    observations: [ observedPass (conformanceProbe "banked-gdn-pool-and-safe-quotient:itf-conformance") bankedGdnPoolAndSafeQuotientDigest,
                    observedPass (faultKillProbe "banked-gdn-pool-and-safe-quotient:non-vacuity-fault-kill") bankedGdnPoolAndSafeQuotientDigest ]

theorem bankedGdnPoolAndSafeQuotient_receipt_admitted :
    bankedGdnPoolAndSafeQuotientReceipt.admitted bankedGdnPoolAndSafeQuotientSubject bankedGdnPoolAndSafeQuotientDigest = true := by
  decide

def bankedGdnPoolAndSafeQuotientEntry : CodeBoundEntry :=
  { layerName := "banked-gdn-pool-and-safe-quotient"
    subject := bankedGdnPoolAndSafeQuotientSubject
    probes := bankedGdnPoolAndSafeQuotientProbes
    digest := bankedGdnPoolAndSafeQuotientDigest
    receipt := bankedGdnPoolAndSafeQuotientReceipt }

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

theorem emmuKvBranchStealTable_receipt_admitted :
    emmuKvBranchStealTableReceipt.admitted emmuKvBranchStealTableSubject emmuKvBranchStealTableDigest = true := by
  decide

def emmuKvBranchStealTableEntry : CodeBoundEntry :=
  { layerName := "emmu-kv-branch-steal-table"
    subject := emmuKvBranchStealTableSubject
    probes := emmuKvBranchStealTableProbes
    digest := emmuKvBranchStealTableDigest
    receipt := emmuKvBranchStealTableReceipt }

def emmuKvTierDramBankSubject : CodeSubject :=
  code_subject "emmu-kv-tier-dram-bank"
    sources: [
      "runtime/emmu-kv/tier-dram-bank.ss" @@ "d20ed290f7f0f2e01107a8ce866e925a",
      "std/lease/emmu-slab-arena.ss" @@ "bc5ad87cc5a924bcfed99fe0b2fff1b6",
      "std/lease/emmu-slab-storage.ss" @@ "45a933f37fda92fdb8c7919bf1b56f20"
    ]
    spec:    ("dev/proofs/quint/emmu_kv_tier_dram_bank_offload_restore_spec.qnt" @@ "56bc516ad4d3885cacfb9bd065a5110b")
    oracle:  ("t/conformance/tier-dram-bank-itf-conformance.ss" @@ "5c2b5ab412881f7e2d2c2fa68aeb06cd")

def emmuKvTierDramBankDigest : String :=
  "8230e3ed49aaed2bafd255ebbe402010"

def emmuKvTierDramBankProbes : List AdversarialProbe :=
  [ conformanceProbe "emmu-kv-tier-dram-bank:itf-conformance",
    faultKillProbe "emmu-kv-tier-dram-bank:non-vacuity-fault-kill" ]

def emmuKvTierDramBankReceipt : RefutationReceipt :=
  code_bound_receipt emmuKvTierDramBankSubject
    digest:       emmuKvTierDramBankDigest
    observations: [ observedPass (conformanceProbe "emmu-kv-tier-dram-bank:itf-conformance") emmuKvTierDramBankDigest,
                    observedPass (faultKillProbe "emmu-kv-tier-dram-bank:non-vacuity-fault-kill") emmuKvTierDramBankDigest ]

theorem emmuKvTierDramBank_receipt_admitted :
    emmuKvTierDramBankReceipt.admitted emmuKvTierDramBankSubject emmuKvTierDramBankDigest = true := by
  decide

def emmuKvTierDramBankEntry : CodeBoundEntry :=
  { layerName := "emmu-kv-tier-dram-bank"
    subject := emmuKvTierDramBankSubject
    probes := emmuKvTierDramBankProbes
    digest := emmuKvTierDramBankDigest
    receipt := emmuKvTierDramBankReceipt }

def emmuKvTierDiskStoreSubject : CodeSubject :=
  code_subject "emmu-kv-tier-disk-store"
    sources: [
      "runtime/emmu-kv/tier-disk-store.ss" @@ "0fd157889875644a061ce351bf389bba",
      "std/lease/emmu-slab-arena.ss" @@ "bc5ad87cc5a924bcfed99fe0b2fff1b6",
      "std/lease/emmu-slab-storage.ss" @@ "45a933f37fda92fdb8c7919bf1b56f20"
    ]
    spec:    ("dev/proofs/quint/emmu_kv_tier_disk_store_persistence_spec.qnt" @@ "4452f96e1f457ef03413be429ec6324d")
    oracle:  ("t/conformance/tier-disk-store-itf-conformance.ss" @@ "45311f8e495fea49249ec9899e5cca8a")

def emmuKvTierDiskStoreDigest : String :=
  "118113f307dce94101fe866775c30857"

def emmuKvTierDiskStoreProbes : List AdversarialProbe :=
  [ conformanceProbe "emmu-kv-tier-disk-store:itf-conformance",
    faultKillProbe "emmu-kv-tier-disk-store:non-vacuity-fault-kill" ]

def emmuKvTierDiskStoreReceipt : RefutationReceipt :=
  code_bound_receipt emmuKvTierDiskStoreSubject
    digest:       emmuKvTierDiskStoreDigest
    observations: [ observedPass (conformanceProbe "emmu-kv-tier-disk-store:itf-conformance") emmuKvTierDiskStoreDigest,
                    observedPass (faultKillProbe "emmu-kv-tier-disk-store:non-vacuity-fault-kill") emmuKvTierDiskStoreDigest ]

theorem emmuKvTierDiskStore_receipt_admitted :
    emmuKvTierDiskStoreReceipt.admitted emmuKvTierDiskStoreSubject emmuKvTierDiskStoreDigest = true := by
  decide

def emmuKvTierDiskStoreEntry : CodeBoundEntry :=
  { layerName := "emmu-kv-tier-disk-store"
    subject := emmuKvTierDiskStoreSubject
    probes := emmuKvTierDiskStoreProbes
    digest := emmuKvTierDiskStoreDigest
    receipt := emmuKvTierDiskStoreReceipt }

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
    oracle:  ("t/conformance/fabric-session-itf-conformance.ss" @@ "e3991b81a445869d3e98e556f1189d23")

def emmuKvFabricSessionDigest : String :=
  "b7133c653af17fb1eca286de368085b2"

def emmuKvFabricSessionProbes : List AdversarialProbe :=
  [ conformanceProbe "emmu-kv-fabric-session:itf-conformance",
    faultKillProbe "emmu-kv-fabric-session:non-vacuity-fault-kill" ]

def emmuKvFabricSessionReceipt : RefutationReceipt :=
  code_bound_receipt emmuKvFabricSessionSubject
    digest:       emmuKvFabricSessionDigest
    observations: [ observedPass (conformanceProbe "emmu-kv-fabric-session:itf-conformance") emmuKvFabricSessionDigest,
                    observedPass (faultKillProbe "emmu-kv-fabric-session:non-vacuity-fault-kill") emmuKvFabricSessionDigest ]

theorem emmuKvFabricSession_receipt_admitted :
    emmuKvFabricSessionReceipt.admitted emmuKvFabricSessionSubject emmuKvFabricSessionDigest = true := by
  decide

def emmuKvFabricSessionEntry : CodeBoundEntry :=
  { layerName := "emmu-kv-fabric-session"
    subject := emmuKvFabricSessionSubject
    probes := emmuKvFabricSessionProbes
    digest := emmuKvFabricSessionDigest
    receipt := emmuKvFabricSessionReceipt }
def allLiveSubjects : List CodeSubject :=
  [ turnQuiescentConfigGovernorSubject, bankedGdnPoolAndSafeQuotientSubject, emmuKvBranchStealTableSubject, emmuKvTierDramBankSubject, emmuKvTierDiskStoreSubject, emmuKvFabricSessionSubject ]

def allLiveEntries : List CodeBoundEntry :=
  [ turnQuiescentConfigGovernorEntry, bankedGdnPoolAndSafeQuotientEntry, emmuKvBranchStealTableEntry, emmuKvTierDramBankEntry, emmuKvTierDiskStoreEntry, emmuKvFabricSessionEntry ]

theorem all_live_subjects_bound :
    allLiveSubjects.all CodeSubject.boundToRealCode = true := by
  decide

theorem all_live_entries_admitted :
    allLiveEntries.all CodeBoundEntry.admitted = true := by
  decide

end Kontinuum.LiveRefutationReceipts
