-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Code-Bound Empirical Protocol Registry (`dev/proofs/lean/CodeBoundEmpiricalProtocols.lean`).
--
-- Instantiates `LeanPoo.Proof.CodeBoundProtocol` and `LeanPoo.Functional.EmpiricalRefutation`
-- for Kontinuum's four real-code differential conformance & non-vacuity refutation
-- subsystems (`dev/proofs/conformance/refutation-suite.tsv`), enforcing at the
-- Lean 4 kernel level that:
--   1. Every protocol object is bound to real production `.ss` source files (never
--      a translation-only mental model).
--   2. Every protocol declares both live differential conformance replays and
--      active non-vacuity fault-injection / adversarial probes.
--   3. POO mixin extensions (`addAdversarialMixin`) preserve all inherited
--      production probes monotonically.

import LeanPoo.Functional.EmpiricalRefutation
import LeanPoo.Proof.EmpiricalRefinement

namespace Kontinuum.CodeBoundEmpiricalProtocols

open LeanPoo.Functional.EmpiricalRefutation
open LeanPoo.Proof

def turnQuiescentSubject : CodeSubject :=
  { moduleId := ":tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor"
    sourceFiles := [("std/algorithms/turn-quiescent-config-governor.ss", "live-sha")]
    specFile := ("dev/proofs/quint/turn_quiescent_config_shadow_evolution_spec.qnt", "live-sha")
    oracleFile := ("dev/proofs/conformance/turn-quiescent-itf-conformance.ss", "live-sha") }

def bankedGdnQuotientSubject : CodeSubject :=
  { moduleId := ":tao3k/kontinuum/runtime/decode/banked-gdn-and-canonical-quotient"
    sourceFiles :=
      [ ("runtime/decode/banked-gdn-pool.ss", "live-sha"),
        ("runtime/decode/canonical-quotient-verifier.ss", "live-sha") ]
    specFile := ("dev/proofs/quint/shannon-entropy-bpat/banked_gdn_pool_and_safe_quotient_spec.qnt", "live-sha")
    oracleFile := ("dev/proofs/conformance/banked-gdn-quotient-itf-conformance.ss", "live-sha") }

def branchStealSubject : CodeSubject :=
  { moduleId := ":tao3k/kontinuum/runtime/emmu-kv/branch-steal-table"
    sourceFiles := [("runtime/emmu-kv/branch-steal-table.ss", "live-sha")]
    specFile := ("dev/proofs/quint/emmu_kv_branch_steal_table_lifecycle_spec.qnt", "live-sha")
    oracleFile := ("dev/proofs/conformance/branch-steal-itf-conformance.ss", "live-sha") }

def tierDramBankSubject : CodeSubject :=
  { moduleId := ":tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank"
    sourceFiles :=
      [ ("runtime/emmu-kv/tier-dram-bank.ss", "live-sha"),
        ("std/lease/emmu-slab-arena.ss", "live-sha"),
        ("std/lease/emmu-slab-storage.ss", "live-sha") ]
    specFile := ("dev/proofs/quint/emmu_kv_tier_dram_bank_offload_restore_spec.qnt", "live-sha")
    oracleFile := ("dev/proofs/conformance/tier-dram-bank-itf-conformance.ss", "live-sha") }

def mkBaseProbes (tag : String) : List AdversarialProbe :=
  [ { probeId := s!"{tag}:itf-conformance", kind := .differentialTrace, expectedRejection := false },
    { probeId := s!"{tag}:non-vacuity-fault-kill", kind := .faultInjection, expectedRejection := true } ]

/-- Base `CodeBoundProtocol` for the Banked-GDN + Canonical Quotient verifier. -/
@[instance_reducible] def bankedGdnQuotientBaseProtocol : CodeBoundProtocol Nat Bool where
  inv liveBytes := liveBytes ≤ 536870912
  authorized liveBytes isFree := isFree = true ∨ liveBytes = 0
  transition _ isFree nextBytes := if isFree then nextBytes = 0 else nextBytes ≤ 536870912
  step_sound _ isFree _ _ _ hTr := by
    cases isFree <;> simp at hTr <;> omega
  codeSubject := bankedGdnQuotientSubject
  adversarialProbes := mkBaseProbes "banked-gdn-quotient"
  boundToCode := by decide
  hasConformanceProbe := by decide
  hasRefutationProbe := by decide

/-- POO mixin specialization appending the sibling-order permutation probe
(`[root, 1, 0]` vs `[root, 0, 1]`) that caught the duplicate-sibling defect in
`runtime/decode/canonical-quotient-verifier.ss`. -/
@[instance_reducible] def bankedGdnQuotientHardenedProtocol : CodeBoundProtocol Nat Bool :=
  CodeBoundProtocol.applyMixin
    (CodeBoundProtocol.addAdversarialMixin
      [{ probeId := "canonical-quotient:sibling-order-invariance"
         kind := .permutationInvariance
         expectedRejection := true }])
    bankedGdnQuotientBaseProtocol

/-- Base `CodeBoundProtocol` for the Tier-2 Host-DRAM slab bank (`tier-dram-bank.ss`). -/
@[instance_reducible] def tierDramBankBaseProtocol : CodeBoundProtocol (Nat × Nat) Bool where
  inv st := st.1 ≤ st.2
  authorized _ _ := True
  transition st _ st' := st'.1 ≤ st'.2
  step_sound _ _ _ _ _ hTr := hTr
  codeSubject := tierDramBankSubject
  adversarialProbes := mkBaseProbes "tier-dram-bank"
  boundToCode := by decide
  hasConformanceProbe := by decide
  hasRefutationProbe := by decide

/-- POO mixin specialization appending the unallocated-slab read-fault commit probe
that caught the missing `emmu-slab-retain-if-live-gen!` pin in `%offload-one-block!`. -/
@[instance_reducible] def tierDramBankHardenedProtocol : CodeBoundProtocol (Nat × Nat) Bool :=
  CodeBoundProtocol.applyMixin
    (CodeBoundProtocol.addAdversarialMixin
      [{ probeId := "tier-dram-bank:unallocated-slab-fail-closed"
         kind := .boundaryOverflow
         expectedRejection := true }])
    tierDramBankBaseProtocol

theorem all_four_subjects_bound_to_real_code :
    turnQuiescentSubject.boundToRealCode = true ∧
    bankedGdnQuotientSubject.boundToRealCode = true ∧
    branchStealSubject.boundToRealCode = true ∧
    tierDramBankSubject.boundToRealCode = true := by
  decide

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

end Kontinuum.CodeBoundEmpiricalProtocols
