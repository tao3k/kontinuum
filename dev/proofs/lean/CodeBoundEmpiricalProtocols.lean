-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Code-Bound Empirical Contract & Protocol Registry (`dev/proofs/lean/CodeBoundEmpiricalProtocols.lean`).
--
-- Imports machine-emitted `LiveRefutationReceipts` (generated and strictly
-- cross-audited by `leanpoo-quint --refute-suite --emit-receipts --audit-lean`)
-- so ZERO placeholder digests remain anywhere in Lean proofs.
--
-- Uses `LeanPoo`'s native POO contract-extension & object system directly
-- (`ObjectContractEmpirical`, `CodeBoundMOP`, `CodeBoundObject`, `CodeContractSyntax`)
-- to certify Kontinuum's six real production subsystems (`t/conformance/refutation-suite.tsv`):
--   1. Declarative Scheme-style `def_code_bound_protocol` definitions bound to
--      live content-addressed production `.ss` files, `.qnt` specs, and
--      `t/conformance/*.ss` oracles.
--   2. C4 CLOS-MOP `code_contract_family` (`contract-and` admissibility + `policy-append`
--      adversarial probes & production sources across Kontinuum runtime layers).
--   3. Concrete kernel-checked admission theorems (`by decide`) proving all six
--      live `RuntimeSubsystemObject`s satisfy `runtimeCodeBoundContract`,
--      `kontinuumRuntimeContractFamily`, and `CertifiedObject` `realCodeSlotObligation`
--      at their real disk digests, while any digest patch automatically invalidates
--      the certificate.

import LeanPoo.Functional.EmpiricalRefutation
import LeanPoo.Functional.ObjectContractEmpirical
import LeanPoo.Object.CodeBoundMOP
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Proof.EmpiricalRefinement
import LeanPoo.Proof.CodeBoundObject
import LiveRefutationReceipts

namespace Kontinuum.CodeBoundEmpiricalProtocols

open LeanPoo.Functional.EmpiricalRefutation
open LeanPoo.Functional.ObjectContract
open LeanPoo.Object
open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Proof
open Kontinuum.LiveRefutationReceipts

/-! ## 1. Six Live Real-Code `CodeBoundProtocol`s + POO Mixin Specializations -/

@[instance_reducible] def bankedGdnBaseSpec : Protocol Nat Bool where
  inv liveBytes := liveBytes ≤ 536870912
  authorized liveBytes isFree := isFree = true ∨ liveBytes = 0
  transition _ isFree nextBytes := if isFree then nextBytes = 0 else nextBytes ≤ 536870912
  step_sound _ isFree _ _ _ hTr := by
    cases isFree <;> simp at hTr <;> omega

def_code_bound_protocol bankedGdnQuotientBaseProtocol (Nat, Bool) where
  protocol: bankedGdnBaseSpec
  subject:  bankedGdnPoolAndSafeQuotientSubject
  probes:   bankedGdnPoolAndSafeQuotientProbes

@[instance_reducible] def bankedGdnQuotientHardenedProtocol : CodeBoundProtocol Nat Bool :=
  CodeBoundProtocol.applyMixin
    (CodeBoundProtocol.addAdversarialMixin
      [permutationKillProbe "canonical-quotient:sibling-order-invariance"])
    bankedGdnQuotientBaseProtocol

@[instance_reducible] def conservationBaseSpec : Protocol (Nat × Nat) Bool where
  inv st := st.1 ≤ st.2
  authorized _ _ := True
  transition _ _ st' := st'.1 ≤ st'.2
  step_sound _ _ _ _ _ hTr := hTr

def_code_bound_protocol turnQuiescentBaseProtocol (Nat × Nat, Bool) where
  protocol: conservationBaseSpec
  subject:  turnQuiescentConfigGovernorSubject
  probes:   turnQuiescentConfigGovernorProbes

def_code_bound_protocol branchStealBaseProtocol (Nat × Nat, Bool) where
  protocol: conservationBaseSpec
  subject:  emmuKvBranchStealTableSubject
  probes:   emmuKvBranchStealTableProbes

def_code_bound_protocol tierDramBankBaseProtocol (Nat × Nat, Bool) where
  protocol: conservationBaseSpec
  subject:  emmuKvTierDramBankSubject
  probes:   emmuKvTierDramBankProbes

@[instance_reducible] def tierDramBankHardenedProtocol : CodeBoundProtocol (Nat × Nat) Bool :=
  CodeBoundProtocol.applyMixin
    (CodeBoundProtocol.addAdversarialMixin
      [boundaryKillProbe "tier-dram-bank:unallocated-slab-fail-closed"])
    tierDramBankBaseProtocol

def_code_bound_protocol tierDiskStoreBaseProtocol (Nat × Nat, Bool) where
  protocol: conservationBaseSpec
  subject:  emmuKvTierDiskStoreSubject
  probes:   emmuKvTierDiskStoreProbes

@[instance_reducible] def tierDiskStoreHardenedProtocol : CodeBoundProtocol (Nat × Nat) Bool :=
  CodeBoundProtocol.applyMixin
    (CodeBoundProtocol.addAdversarialMixin
      [faultKillProbe "tier-disk-store:inplace-corrupt-self-heal"])
    tierDiskStoreBaseProtocol

def_code_bound_protocol fabricSessionBaseProtocol (Nat × Nat, Bool) where
  protocol: conservationBaseSpec
  subject:  emmuKvFabricSessionSubject
  probes:   emmuKvFabricSessionProbes

@[instance_reducible] def fabricSessionHardenedProtocol : CodeBoundProtocol (Nat × Nat) Bool :=
  CodeBoundProtocol.applyMixin
    (CodeBoundProtocol.addAdversarialMixin
      [concurrencyKillProbe "fabric-session:atomic-close-fence-barrier"])
    fabricSessionBaseProtocol

/-! ## 2. Native C4 CLOS-MOP `code_contract_family` Over Live Kontinuum Layers -/

structure RuntimeSubsystemObject where
  precedenceChain : List String
  subsystemName : String
  subject : CodeSubject
  probes : List AdversarialProbe
  digest : String
  receipt : RefutationReceipt
  deriving DecidableEq, Repr

instance : C4Dispatch RuntimeSubsystemObject where
  precedence obj := obj.precedenceChain

def runtimeObjectView : View RuntimeSubsystemObject String String where
  isObject _ := true
  prototype obj := !obj.precedenceChain.isEmpty
  names _ := ["subsystemName"]
  lookup obj k := if k == "subsystemName" then some obj.subsystemName else none

def runtimeStructuralContract :
    Contract RuntimeSubsystemObject String String CodeBindingDetail :=
  Contract.strictRecord runtimeObjectView
    [ { name := "subsystemName"
        check := fun v path =>
          if v.isEmpty then [.rejected path (.unboundSourceFiles v)] else [] } ]

def runtimeCodeBinding : CodeBinding RuntimeSubsystemObject where
  obligation obj := code_bound_obligation obj.subject probes: obj.probes
  receipt obj := obj.receipt
  currentDigest obj := obj.digest

/-- Real-code `ObjectContract` strengthened via `<&>` (`refineWithCodeRefutation`). -/
def runtimeCodeBoundContract :
    Contract RuntimeSubsystemObject String String CodeBindingDetail :=
  runtimeStructuralContract <&> (runtimeCodeBinding, id)

/-- C4 CLOS-MOP real-code contract family across Kontinuum's runtime layers:
`contract-and` enforces admissibility across every ancestor layer, while
`policy-append` accumulates all adversarial probes and live production sources. -/
def kontinuumRuntimeContractFamily :=
  code_contract_family (RuntimeSubsystemObject, String, CodeBindingDetail) {
    layer: "KontinuumRuntimeBase"
      contract: runtimeStructuralContract
      binding:  runtimeCodeBinding
      detail:   id
    guard: "TurnQuiescentGovernor"
      check:   (fun obj => if obj.digest.isEmpty then [.rejected [] (.emptyDigest obj.subsystemName)] else [])
      probes:  (fun _ => turnQuiescentConfigGovernorProbes)
      sources: (fun _ => turnQuiescentConfigGovernorSubject.sourceFiles)
    guard: "CanonicalQuotientVerifier"
      check:   (fun obj => if obj.digest.isEmpty then [.rejected [] (.emptyDigest obj.subsystemName)] else [])
      probes:  (fun _ => [permutationKillProbe "canonical-quotient:sibling-order-invariance"])
      sources: (fun _ => bankedGdnPoolAndSafeQuotientSubject.sourceFiles)
    guard: "EmmuKvBranchStealTable"
      check:   (fun obj => if obj.digest.isEmpty then [.rejected [] (.emptyDigest obj.subsystemName)] else [])
      probes:  (fun _ => emmuKvBranchStealTableProbes)
      sources: (fun _ => emmuKvBranchStealTableSubject.sourceFiles)
    guard: "EmmuKvTierDramBank"
      check:   (fun obj => if obj.digest.isEmpty then [.rejected [] (.emptyDigest obj.subsystemName)] else [])
      probes:  (fun _ => [boundaryKillProbe "tier-dram-bank:unallocated-slab-fail-closed"])
      sources: (fun _ => emmuKvTierDramBankSubject.sourceFiles)
    guard: "EmmuKvTierDiskStore"
      check:   (fun obj => if obj.digest.isEmpty then [.rejected [] (.emptyDigest obj.subsystemName)] else [])
      probes:  (fun _ => [faultKillProbe "tier-disk-store:inplace-corrupt-self-heal"])
      sources: (fun _ => emmuKvTierDiskStoreSubject.sourceFiles)
    guard: "EmmuKvFabricSession"
      check:   (fun obj => if obj.digest.isEmpty then [.rejected [] (.emptyDigest obj.subsystemName)] else [])
      probes:  (fun _ => [concurrencyKillProbe "fabric-session:atomic-close-fence-barrier"])
      sources: (fun _ => emmuKvFabricSessionSubject.sourceFiles)
  }

/-! ## 3. Six Concrete Live Subsystem Objects Bound to Disk Receipts -/

def turnQuiescentLiveObject : RuntimeSubsystemObject :=
  { precedenceChain := ["TurnQuiescentGovernor", "KontinuumRuntimeBase"]
    subsystemName := "turn-quiescent-config-governor"
    subject := turnQuiescentConfigGovernorSubject
    probes := turnQuiescentConfigGovernorProbes
    digest := turnQuiescentConfigGovernorDigest
    receipt := turnQuiescentConfigGovernorReceipt }

def bankedGdnQuotientLiveObject : RuntimeSubsystemObject :=
  { precedenceChain := ["CanonicalQuotientVerifier", "KontinuumRuntimeBase"]
    subsystemName := "banked-gdn-pool-and-safe-quotient"
    subject := bankedGdnPoolAndSafeQuotientSubject
    probes := bankedGdnPoolAndSafeQuotientProbes
    digest := bankedGdnPoolAndSafeQuotientDigest
    receipt := bankedGdnPoolAndSafeQuotientReceipt }

def branchStealLiveObject : RuntimeSubsystemObject :=
  { precedenceChain := ["EmmuKvBranchStealTable", "KontinuumRuntimeBase"]
    subsystemName := "emmu-kv-branch-steal-table"
    subject := emmuKvBranchStealTableSubject
    probes := emmuKvBranchStealTableProbes
    digest := emmuKvBranchStealTableDigest
    receipt := emmuKvBranchStealTableReceipt }

def tierDramBankLiveObject : RuntimeSubsystemObject :=
  { precedenceChain := ["EmmuKvTierDramBank", "KontinuumRuntimeBase"]
    subsystemName := "emmu-kv-tier-dram-bank"
    subject := emmuKvTierDramBankSubject
    probes := emmuKvTierDramBankProbes
    digest := emmuKvTierDramBankDigest
    receipt := emmuKvTierDramBankReceipt }

def tierDiskStoreLiveObject : RuntimeSubsystemObject :=
  { precedenceChain := ["EmmuKvTierDiskStore", "KontinuumRuntimeBase"]
    subsystemName := "emmu-kv-tier-disk-store"
    subject := emmuKvTierDiskStoreSubject
    probes := emmuKvTierDiskStoreProbes
    digest := emmuKvTierDiskStoreDigest
    receipt := emmuKvTierDiskStoreReceipt }

def fabricSessionLiveObject : RuntimeSubsystemObject :=
  { precedenceChain := ["EmmuKvFabricSession", "KontinuumRuntimeBase"]
    subsystemName := "emmu-kv-fabric-session"
    subject := emmuKvFabricSessionSubject
    probes := emmuKvFabricSessionProbes
    digest := emmuKvFabricSessionDigest
    receipt := emmuKvFabricSessionReceipt }

def allLiveRuntimeObjects : List RuntimeSubsystemObject :=
  [ turnQuiescentLiveObject,
    bankedGdnQuotientLiveObject,
    branchStealLiveObject,
    tierDramBankLiveObject,
    tierDiskStoreLiveObject,
    fabricSessionLiveObject ]

/-! ## 4. `CertifiedObject` Real-Code Slot Obligation & Digest-Patch Invalidation -/

inductive RuntimeSlotKey where
  | subject
  | digest
  | receipt
  | probes
  | telemetryTag
  deriving DecidableEq, BEq, Hashable, Repr

def RuntimeSlotVal : RuntimeSlotKey → Type
  | .subject => CodeSubject
  | .digest => String
  | .receipt => RefutationReceipt
  | .probes => List AdversarialProbe
  | .telemetryTag => String

def runtimeRealCodeSlotObligation :
    Obligation RuntimeSlotKey (fun k => Option (RuntimeSlotVal k)) :=
  realCodeSlotObligation .subject .digest .receipt .probes id id id id

def slotStateOfLiveObject (obj : RuntimeSubsystemObject) :
    LeanPoo.Proof.State RuntimeSlotKey (fun k => Option (RuntimeSlotVal k))
  | .subject => some obj.subject
  | .digest => some obj.digest
  | .receipt => some obj.receipt
  | .probes => some obj.probes
  | .telemetryTag => some obj.subsystemName

/-! ## 5. Kernel-Checked Live Admission, Soundness & Invalidation Theorems -/

theorem all_six_live_objects_pass_code_contract :
    allLiveRuntimeObjects.all (fun obj => (diagnose runtimeCodeBoundContract obj []).isEmpty) = true := by
  decide

#guard
  (match kontinuumRuntimeContractFamily with
   | .ok fam =>
       allLiveRuntimeObjects.all fun obj =>
         match fam.checkAdmissible obj with
         | .ok true => true
         | _ => false
   | .error _ => false) == true

theorem all_six_live_slot_obligations_hold :
    runtimeRealCodeSlotObligation.holds (slotStateOfLiveObject turnQuiescentLiveObject) ∧
    runtimeRealCodeSlotObligation.holds (slotStateOfLiveObject bankedGdnQuotientLiveObject) ∧
    runtimeRealCodeSlotObligation.holds (slotStateOfLiveObject branchStealLiveObject) ∧
    runtimeRealCodeSlotObligation.holds (slotStateOfLiveObject tierDramBankLiveObject) ∧
    runtimeRealCodeSlotObligation.holds (slotStateOfLiveObject tierDiskStoreLiveObject) ∧
    runtimeRealCodeSlotObligation.holds (slotStateOfLiveObject fabricSessionLiveObject) := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩ <;>
    (dsimp [runtimeRealCodeSlotObligation, realCodeSlotObligation, slotStateOfLiveObject]; decide)

theorem hardened_quotient_discharges_base
    (r : RefutationReceipt) (digest : String)
    (hDis : bankedGdnQuotientHardenedProtocol.obligation.dischargedBy r digest = true) :
    bankedGdnQuotientBaseProtocol.obligation.dischargedBy r digest = true :=
  CodeBoundProtocol.addAdversarialMixin_discharges_parent _ _ r digest hDis

theorem hardened_dram_bank_discharges_base
    (r : RefutationReceipt) (digest : String)
    (hDis : tierDramBankHardenedProtocol.obligation.dischargedBy r digest = true) :
    tierDramBankBaseProtocol.obligation.dischargedBy r digest = true :=
  CodeBoundProtocol.addAdversarialMixin_discharges_parent _ _ r digest hDis

theorem hardened_disk_store_discharges_base
    (r : RefutationReceipt) (digest : String)
    (hDis : tierDiskStoreHardenedProtocol.obligation.dischargedBy r digest = true) :
    tierDiskStoreBaseProtocol.obligation.dischargedBy r digest = true :=
  CodeBoundProtocol.addAdversarialMixin_discharges_parent _ _ r digest hDis

theorem hardened_fabric_session_discharges_base
    (r : RefutationReceipt) (digest : String)
    (hDis : fabricSessionHardenedProtocol.obligation.dischargedBy r digest = true) :
    fabricSessionBaseProtocol.obligation.dischargedBy r digest = true :=
  CodeBoundProtocol.addAdversarialMixin_discharges_parent _ _ r digest hDis

theorem runtime_contract_rejects_digest_drift (obj : RuntimeSubsystemObject)
    (hDrift : obj.receipt.targetDigest ≠ obj.digest) :
    diagnose runtimeCodeBoundContract obj [] ≠ [] :=
  refineWithCodeRefutation_rejects_digest_drift
    runtimeStructuralContract runtimeCodeBinding id obj [] hDrift

theorem runtime_digest_patch_invalidates_certified_object
    {plan : LeanPoo.Object.Plan RuntimeSlotKey RuntimeSlotVal}
    (obj : CertifiedObject RuntimeSlotKey RuntimeSlotVal plan)
    (patch : Patch RuntimeSlotKey (fun k => Option (RuntimeSlotVal k)))
    (hOwned : runtimeRealCodeSlotObligation ∈ obj.obligations)
    (hDigestTouched : RuntimeSlotKey.digest ∈ patch.touched) :
    runtimeRealCodeSlotObligation ∈
      pending (proofObjectOfInstance obj.instanceValue obj.obligations) patch :=
  digest_patch_invalidates_realCodeSlotObligation obj
    .subject .digest .receipt .probes id id id id patch hOwned hDigestTouched

end Kontinuum.CodeBoundEmpiricalProtocols
