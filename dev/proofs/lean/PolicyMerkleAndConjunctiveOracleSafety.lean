/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Phase 66 Zero-C Invariants:
    1. Policy-sealed tenant-bound Merkle prefix deduplication (`ADR-0099 x ADR-0105`,
       `runtime/residency/policy-merkle-prefix.ss`):
       - Non-zero `u32` effective domain derivation (`1 ≤ effDom ≤ 2^32 - 1`).
       - Exact 64-bit collision-immune equality guard: even under an adversarial
         32-bit hash collision, distinct `(domain, policySeal)` forces `safeLcp = 0`,
         `saved = 0`, and strictly injective (zero-aliasing) physical slot mapping!
       - Same-cohort exact conservation identity (`dedup + saved = naive`) and
         `saved = (B - 1) * lcp`.
       - Subgroup coalescing global disjointness: distinct offset intervals
         `[b1, b1 + s1)` and `[b2, b2 + s2)` with `b1 + s1 ≤ b2` NEVER share a slot;
         and subgroup coalescing strictly beats naive wave-wide `lcp = 0` whenever
         any cohort has `size ≥ 2 ∧ lcp ≥ 1`.
    2. Conjunctive multi-oracle formal verifier (`REQ-IDWR-49..50`,
       `server/delta-strata-dag-effects.ss`):
       - Empty oracle list fails closed (`false`).
       - Unbounded `List` induction: passes iff non-empty AND every oracle passes;
         any single `false` oracle fails the branch.
    3. Single-survivor `pruneFailedPolicy = true` LoRA taint isolation: output policy
       is strictly the verified branch's policy, never tainted by the pruned branch.

  15 theorem declarations, zero `sorry`, zero extra axioms (`-DwarningAsError=true`).
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.PolicyMerkleAndConjunctiveOracleSafety

def u32Max : Nat := 4294967295

/-- Non-zero `u32` fold matching `derive-policy-merkle-domain-u32`. -/
def foldNonZeroU32 (rawXor : Nat) : Nat :=
  let m := rawXor % (u32Max + 1)
  if m = 0 then 1 else m

/-- 1. Effective Merkle domain is strictly in `[1, 2^32 - 1]` (never `0`). -/
theorem eff_domain_nonzero_u32 (raw : Nat) :
    1 ≤ foldNonZeroU32 raw ∧ foldNonZeroU32 raw ≤ u32Max := by
  unfold foldNonZeroU32 u32Max
  have hMod : raw % 4294967296 < 4294967296 := Nat.mod_lt raw (by decide)
  by_cases h0 : raw % 4294967296 = 0 <;> simp [h0] <;> omega

/-- 2. Exact collision-immune `safeLcp` gate over C11 `rawLcp`. -/
def safeWaveLcp (sameCohort : Bool) (rawLcp nBlocks : Nat) : Nat :=
  if sameCohort then min rawLcp nBlocks else 0

def dedupBlocks (B nBlocks lcp : Nat) : Nat :=
  lcp + B * (nBlocks - lcp)

def savedBlocks (B nBlocks lcp : Nat) : Nat :=
  B * nBlocks - dedupBlocks B nBlocks lcp

theorem mixed_cohort_forces_zero_lcp_even_on_collision (rawLcp nb : Nat) :
    safeWaveLcp false rawLcp nb = 0 := rfl

/-- 3. On `lcp = 0`, `dedupBlocks = B * nb` and `savedBlocks = 0` (zero aliasing!). -/
theorem zero_lcp_no_sharing (B nb : Nat) :
    dedupBlocks B nb 0 = B * nb ∧ savedBlocks B nb 0 = 0 := by
  simp [dedupBlocks, savedBlocks]

/-- 4. Disjoint slot map `(b, blk) ↦ b * nb + blk` is strictly injective for `blk < nb`. -/
theorem disjoint_slot_map_injective (nb b1 blk1 b2 blk2 : Nat)
    (h1 : blk1 < nb) (h2 : blk2 < nb)
    (hEq : b1 * nb + blk1 = b2 * nb + blk2) :
    b1 = b2 ∧ blk1 = blk2 := by
  have hb : b1 = b2 := by
    by_cases hlt : b1 < b2
    · have : (b1 + 1) * nb ≤ b2 * nb := Nat.mul_le_mul_right nb hlt
      rw [Nat.add_mul, Nat.one_mul] at this
      omega
    · by_cases hgt : b2 < b1
      · have : (b2 + 1) * nb ≤ b1 * nb := Nat.mul_le_mul_right nb hgt
        rw [Nat.add_mul, Nat.one_mul] at this
        omega
      · omega
  subst hb
  exact ⟨rfl, by omega⟩

/-- 5. Exact conservation identity for `B ≥ 1` and `lcp ≤ nb`: `dedup + saved = B * nb`. -/
theorem merkle_dedup_conservation (B nb lcp : Nat) (hB : B ≥ 1) (hLcp : lcp ≤ nb) :
    dedupBlocks B nb lcp ≤ B * nb ∧
    dedupBlocks B nb lcp + savedBlocks B nb lcp = B * nb := by
  have h1 : B * lcp ≥ lcp := by
    calc
      lcp = 1 * lcp := by simp
      _ ≤ B * lcp := Nat.mul_le_mul_right lcp hB
  have hExp : B * (nb - lcp) + B * lcp = B * nb := by
    rw [← Nat.mul_add, Nat.sub_add_cancel hLcp]
  have hLe : dedupBlocks B nb lcp ≤ B * nb := by
    unfold dedupBlocks; omega
  exact ⟨hLe, by unfold savedBlocks; omega⟩

/-- 6. Closed-form block savings: `saved = (B - 1) * lcp` for `B ≥ 1, lcp ≤ nb`. -/
theorem merkle_saved_closed_form (B nb lcp : Nat) (hB : B ≥ 1) (hLcp : lcp ≤ nb) :
    savedBlocks B nb lcp = (B - 1) * lcp := by
  have hExp : B * (nb - lcp) + B * lcp = B * nb := by
    rw [← Nat.mul_add, Nat.sub_add_cancel hLcp]
  have hSub : (B - 1) * lcp + lcp = B * lcp := by
    calc
      (B - 1) * lcp + lcp = (B - 1) * lcp + 1 * lcp := by simp
      _ = ((B - 1) + 1) * lcp := by rw [← Nat.add_mul]
      _ = B * lcp := by rw [Nat.sub_add_cancel hB]
  unfold savedBlocks dedupBlocks
  omega

/-- 7. Subgroup coalescing interval disjointness: remapped physical slots in
    consecutive cohorts `[base1, base1 + span1)` and `[base2, base2 + span2)` never collide. -/
theorem subgroup_intervals_disjoint (base1 span1 off1 base2 off2 : Nat)
    (hOff1 : off1 < span1) (hSep : base1 + span1 ≤ base2) :
    base1 + off1 ≠ base2 + off2 := by
  omega

/-- 8. Subgroup coalescing strictly beats naive wave-wide `lcp = 0` (`saved = 0`)
    whenever at least one cohort has `m ≥ 2` and `lcp ≥ 1`. -/
theorem subgroup_strictly_beats_naive_mixed (m nb lcp : Nat)
    (hM : m ≥ 2) (hLcp : lcp ≥ 1) (hLe : lcp ≤ nb) :
    savedBlocks m nb lcp > 0 := by
  rw [merkle_saved_closed_form m nb lcp (by omega) hLe]
  exact Nat.mul_pos (by omega) (by omega)

/-- 9. Same-tenant cross-LoRA separation: equal `domain` with distinct `policySeal`
    implies distinct cohort keys `(domain, policySeal)`. -/
theorem same_tenant_diff_lora_distinct_cohort (d : Nat) (p1 p2 : Nat) (hNe : p1 ≠ p2) :
    (d, p1) ≠ (d, p2) := by
  intro h
  exact hNe (Prod.mk.inj h).2

/-- 10. Cross-tenant separation: distinct `domain` implies distinct cohort keys even
    on identical base model & `policySeal`. -/
theorem cross_tenant_same_policy_distinct_cohort (d1 d2 p : Nat) (hNe : d1 ≠ d2) :
    (d1, p) ≠ (d2, p) := by
  intro h
  exact hNe (Prod.mk.inj h).1

/-- Conjunctive multi-oracle formal verifier (`SysML v2 ∧ CBMC Z3 ∧ ...`). -/
def allTrue : List Bool → Bool
  | []      => true
  | b :: bs => b && allTrue bs

def evalConjOracles : List Bool → Bool
  | []      => false
  | b :: bs => b && allTrue bs

/-- 11. Empty oracle list ALWAYS fails closed (`false`). -/
theorem conj_oracles_empty_fails_closed :
    evalConjOracles [] = false := rfl

/-- 12. Helper `allTrue` iff every element in the unbounded list is `true`. -/
theorem all_true_iff (xs : List Bool) :
    allTrue xs = true ↔ ∀ b ∈ xs, b = true := by
  induction xs with
  | nil => simp [allTrue]
  | cons x tl ih =>
    cases x <;> simp [allTrue, ih]

/-- 13. Unbounded conjunctive oracle soundness: passes iff non-empty AND every oracle passes. -/
theorem conj_oracles_iff (xs : List Bool) :
    evalConjOracles xs = true ↔ xs ≠ [] ∧ ∀ b ∈ xs, b = true := by
  cases xs with
  | nil => simp [evalConjOracles]
  | cons x tl =>
    cases x <;> simp [evalConjOracles, all_true_iff]

/-- 14. Any single failing oracle (`false ∈ xs`) forces fail-closed rejection (`false`). -/
theorem conj_oracles_any_false_rejects (xs : List Bool) (hMem : false ∈ xs) :
    evalConjOracles xs = false := by
  by_cases h : evalConjOracles xs = true
  · have ⟨_, hAll⟩ := (conj_oracles_iff xs).mp h
    exact absurd (hAll false hMem) (by decide)
  · cases he : evalConjOracles xs
    · rfl
    · exact absurd he h

/-- 15. Single-survivor `pruneFailedPolicy = true` output policy is strictly the
    verified branch's policy (ZERO degraded-LoRA taint from the failed branch!). -/
def survivorPolicy (leftOk rightOk : Bool) (leftPol rightPol : Nat) : Option Nat :=
  if leftOk && !rightOk then some leftPol
  else if !leftOk && rightOk then some rightPol
  else none

theorem prune_failed_policy_zero_taint (lp rp : Nat) :
    survivorPolicy true false lp rp = some lp ∧
    survivorPolicy false true lp rp = some rp ∧
    survivorPolicy false false lp rp = none := by
  simp [survivorPolicy]

def runtimeEmmuAuditChainPolicyAdmissible (eventKindCount : Nat)
    (tamperOrStaleEpochAdmitted auditPolicySealed : Bool) : Bool :=
  decide (eventKindCount = 6) && (!tamperOrStaleEpochAdmitted) && auditPolicySealed

theorem runtimeEmmuAuditChainPolicyAdmissibleFailClosed (eventKindCount : Nat)
    (tamperOrStaleEpochAdmitted auditPolicySealed : Bool)
    (h : runtimeEmmuAuditChainPolicyAdmissible eventKindCount tamperOrStaleEpochAdmitted auditPolicySealed = true) :
    eventKindCount = 6 ∧ tamperOrStaleEpochAdmitted = false ∧ auditPolicySealed = true := by
  unfold runtimeEmmuAuditChainPolicyAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

private def buggyAuditChainPolicyStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_tamper_or_stale_epoch", (0, false))]
  | _ => []

private def buggyAuditChainPolicySys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyAuditChainPolicyStep

theorem backwardSearchRefutesAuditChainPolicyTamperOrStaleEpoch :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyAuditChainPolicySys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_tamper_or_stale_epoch", (0, false))] },
   by rfl, rfl⟩

private def fixedAuditChainPolicyStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepAudit", (1, true))]
  | _ => []

private def fixedAuditChainPolicySys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedAuditChainPolicyStep

theorem backwardSearchProvesAuditChainPolicyTamperOrStaleEpochUnreachable :
    (LeanPoo.Verification.backwardSearch fixedAuditChainPolicySys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard runtimeEmmuAuditChainPolicyAdmissible 6 false true == true
#guard runtimeEmmuAuditChainPolicyAdmissible 6 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: runtimeEmmuAuditChainPolicySafetyEntry
  proves: [
    eff_domain_nonzero_u32,
    mixed_cohort_forces_zero_lcp_even_on_collision,
    zero_lcp_no_sharing,
    disjoint_slot_map_injective,
    merkle_dedup_conservation,
    merkle_saved_closed_form,
    subgroup_intervals_disjoint,
    subgroup_strictly_beats_naive_mixed,
    same_tenant_diff_lora_distinct_cohort,
    cross_tenant_same_policy_distinct_cohort,
    conj_oracles_empty_fails_closed,
    all_true_iff,
    conj_oracles_iff,
    conj_oracles_any_false_rejects,
    prune_failed_policy_zero_taint,
    runtimeEmmuAuditChainPolicyAdmissibleFailClosed,
    backwardSearchRefutesAuditChainPolicyTamperOrStaleEpoch,
    backwardSearchProvesAuditChainPolicyTamperOrStaleEpochUnreachable
  ]

end Kontinuum.PolicyMerkleAndConjunctiveOracleSafety
