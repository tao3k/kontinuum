/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Modular Lean 4 Safety Proofs built directly on `tao3k/lean-poo`
   (`LeanPoo.C4.VerifiedOrder`, `LeanPoo.Proof.Patch`, `LeanPoo.Proof.Batch`,
   `LeanPoo.Proof.Invalidation`) for Phase-Split Masked MIMO 8x8 Dark-Slot
   Multiplexing, All-or-Nothing Whole-Row MoE Eviction, and Idempotent-First
   Canonical Quotient-Space Bisimulation `H(Y / ~)` with KL Gate.

   Strictly ZERO `sorry`, ZERO `axiom`, compiles cleanly under `-DwarningAsError=true`.
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.PersistentCpsMimo.MimoDarkSlotAndQuotient

open LeanPoo.C4
open LeanPoo.Proof

/-! ## 0. `tao3k/lean-poo` C4 Admission Lattice, Frame & Obligation Isolation -/

private def mimoQuotientGraph : Graph := ⟨[
  ⟨"WholeRowEvict",               [],                                                      true⟩,
  ⟨"StrictExpertSubsetPiggyback", [["WholeRowEvict"]],                                     false⟩,
  ⟨"SameParentCounterfactual",    [["WholeRowEvict"]],                                     false⟩,
  ⟨"PrimarySpineLane",            [["StrictExpertSubsetPiggyback", "SameParentCounterfactual"]], false⟩
]⟩

private def mimoQuotientOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard mimoQuotientOrder mimoQuotientGraph "PrimarySpineLane" ==
  some ["PrimarySpineLane", "StrictExpertSubsetPiggyback", "SameParentCounterfactual", "WholeRowEvict"]

/-- Theorem (`LeanPoo.C4.VerifiedOrder`): Any verified C4 linearization of the
    MIMO dark-slot & quotient admission hierarchy is strictly duplicate-free. -/
theorem mimo_quotient_c4_admission_order_nodup (g : Graph) (root : String)
    (order : VerifiedOrder g root) :
    order.output.Nodup :=
  order.nodup

inductive MimoWaveSlot where
  | primarySpineTokens
  | primaryStrictMode
  | darkSlotMask
  | darkRowEvictCount
  deriving DecidableEq

def mimoWaveSlotType : MimoWaveSlot → Type
  | .primarySpineTokens => Nat
  | .primaryStrictMode  => Bool
  | .darkSlotMask       => Nat
  | .darkRowEvictCount  => Nat

/-- Patch applied when off-spine MoE dark rows are evicted whole-row:
    updates ONLY `darkSlotMask` and `darkRowEvictCount`, preserving primary
    spine tokens and strict-bit `0-ULP` mode identically. -/
def darkRowEvictPatch (nextMask nextEvicts : Nat) :
    Patch MimoWaveSlot mimoWaveSlotType :=
  Patch.setMany
    [⟨MimoWaveSlot.darkSlotMask, nextMask⟩,
     ⟨MimoWaveSlot.darkRowEvictCount, nextEvicts⟩]

/-- Theorem (`LeanPoo.Proof.Batch` + `Patch.frame`): Whole-row dark-slot eviction
    never mutates `primarySpineTokens` or `primaryStrictMode`. -/
theorem mimo_dark_row_eviction_preserves_primary_spine_and_strict_mode
    (st : State MimoWaveSlot mimoWaveSlotType) (nextMask nextEvicts : Nat) :
    (darkRowEvictPatch nextMask nextEvicts).apply st .primarySpineTokens = st .primarySpineTokens ∧
    (darkRowEvictPatch nextMask nextEvicts).apply st .primaryStrictMode = st .primaryStrictMode := by
  have ht := Patch.setMany_touched
    (updates := ([⟨MimoWaveSlot.darkSlotMask, nextMask⟩,
                  ⟨MimoWaveSlot.darkRowEvictCount, nextEvicts⟩] : List (Sigma mimoWaveSlotType)))
  constructor
  · apply (darkRowEvictPatch nextMask nextEvicts).frame; unfold darkRowEvictPatch; rw [ht]; simp
  · apply (darkRowEvictPatch nextMask nextEvicts).frame; unfold darkRowEvictPatch; rw [ht]; simp

def primarySpineZeroUlpObligation (expectedTok : Nat) :
    Obligation MimoWaveSlot mimoWaveSlotType where
  dependencies := [.primarySpineTokens, .primaryStrictMode]
  holds        := fun st => st .primarySpineTokens = expectedTok ∧ st .primaryStrictMode = true
  stable       := by
    intro before after hAgree hHolds
    have h1 := hAgree .primarySpineTokens (by simp)
    have h2 := hAgree .primaryStrictMode (by simp)
    rw [← h1, ← h2]
    exact hHolds

/-- Theorem (`LeanPoo.Proof.Invalidation`): Evicting off-spine MIMO dark rows
    generates ZERO changed dependencies for the primary spine's `0-ULP`
    obligation, keeping it certified across arbitrary dark-row churn. -/
theorem mimo_dark_row_eviction_keeps_primary_obligation_certified
    (obj : ProofObject MimoWaveSlot mimoWaveSlotType)
    (expectedTok nextMask nextEvicts : Nat) :
    changedDependencies (primarySpineZeroUlpObligation expectedTok) (darkRowEvictPatch nextMask nextEvicts) = [] ∧
    primarySpineZeroUlpObligation expectedTok ∉ pending obj (darkRowEvictPatch nextMask nextEvicts) := by
  have ht := Patch.setMany_touched
    (updates := ([⟨MimoWaveSlot.darkSlotMask, nextMask⟩,
                  ⟨MimoWaveSlot.darkRowEvictCount, nextEvicts⟩] : List (Sigma mimoWaveSlotType)))
  have hEmpty : changedDependencies (primarySpineZeroUlpObligation expectedTok)
      (darkRowEvictPatch nextMask nextEvicts) = [] := by
    unfold changedDependencies primarySpineZeroUlpObligation darkRowEvictPatch
    rw [ht]
    simp
  refine ⟨hEmpty, ?_⟩
  intro hMem
  have hIff := (mem_pending_iff obj (darkRowEvictPatch nextMask nextEvicts)
    (primarySpineZeroUlpObligation expectedTok)).mp hMem
  rcases hIff with ⟨_, hAff⟩ | hInPatch
  · apply hAff
    intro k hDep hTouch
    have hIn : k ∈ changedDependencies (primarySpineZeroUlpObligation expectedTok)
        (darkRowEvictPatch nextMask nextEvicts) := by
      simp [changedDependencies, hDep, hTouch]
    simp [hEmpty] at hIn
  · unfold darkRowEvictPatch Patch.setMany at hInPatch
    simp at hInPatch

/-! ## 1. Idempotent Canonical Quotient-Space Bisimulation `H(Y / ~)` -/

def canonicalNorm (tok : Nat) : Nat := (tok / 2) * 2

theorem canonical_projection_idempotent (tok : Nat) :
    canonicalNorm (canonicalNorm tok) = canonicalNorm tok := by
  unfold canonicalNorm; omega

theorem unnormalized_quotient_draft_causes_state_transcript_schizophrenia :
    ∃ (draftTok targetTok : Nat),
      canonicalNorm draftTok = canonicalNorm targetTok ∧
      draftTok ≠ canonicalNorm targetTok := by
  refine ⟨3, 2, by decide, by decide⟩

theorem idempotent_canonical_draft_quotient_bisimulation
    (draftTok targetTok pCanon pSyn : Nat)
    (hDraftCanon : canonicalNorm draftTok = draftTok)
    (hQuotMatch  : draftTok = canonicalNorm targetTok) :
    draftTok = canonicalNorm targetTok ∧
    canonicalNorm draftTok = canonicalNorm targetTok ∧
    pCanon <= pCanon + pSyn := by
  refine ⟨hQuotMatch, ?_, by omega⟩
  rw [hDraftCanon, hQuotMatch]

def quotientAdmitIdempotentFirst
    (quotientActive : Bool)
    (norm : Nat → Nat)
    (draftTok targetTok klLimitMilli klDeltaMilli : Nat) : Bool :=
  if !quotientActive then
    decide (draftTok = targetTok)
  else if norm draftTok != draftTok then
    false
  else if draftTok == targetTok then
    true
  else
    decide (norm draftTok = norm targetTok) &&
    (decide (klLimitMilli = 0) || decide (klDeltaMilli ≤ klLimitMilli))

theorem quotient_idempotence_first_subalphabet_closure_and_kl_gate
    (norm : Nat → Nat) (draftTok targetTok klLimitMilli klDeltaMilli : Nat) :
    (quotientAdmitIdempotentFirst true norm draftTok targetTok klLimitMilli klDeltaMilli = true →
      norm draftTok = draftTok ∧ norm draftTok = norm targetTok) ∧
    (norm draftTok ≠ draftTok →
      quotientAdmitIdempotentFirst true norm draftTok draftTok klLimitMilli klDeltaMilli = false) ∧
    (klLimitMilli > 0 → draftTok ≠ targetTok →
      quotientAdmitIdempotentFirst true norm draftTok targetTok klLimitMilli klDeltaMilli = true →
      klDeltaMilli ≤ klLimitMilli) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hAdmit
    unfold quotientAdmitIdempotentFirst at hAdmit
    simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte] at hAdmit
    by_cases hIdem : norm draftTok = draftTok
    · have hNeFalse : (norm draftTok != draftTok) = false := by simp [hIdem]
      simp only [hNeFalse, Bool.false_eq_true, ↓reduceIte] at hAdmit
      by_cases hEq : draftTok = targetTok
      · subst hEq; exact ⟨hIdem, rfl⟩
      · have hEqFalse : (draftTok == targetTok) = false := by simp [hEq]
        simp only [hEqFalse, Bool.false_eq_true, ↓reduceIte,
                   Bool.and_eq_true, decide_eq_true_eq] at hAdmit
        exact ⟨hIdem, hAdmit.1⟩
    · have hNeTrue : (norm draftTok != draftTok) = true := by simp [hIdem]
      simp [hNeTrue] at hAdmit
  · intro hNotIdem
    unfold quotientAdmitIdempotentFirst
    have hNeTrue : (norm draftTok != draftTok) = true := by simp [hNotIdem]
    simp [hNeTrue]
  · intro hKlPos hNe hAdmit
    unfold quotientAdmitIdempotentFirst at hAdmit
    simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte] at hAdmit
    by_cases hIdem : norm draftTok = draftTok
    · have hNeFalse : (norm draftTok != draftTok) = false := by simp [hIdem]
      have hEqFalse : (draftTok == targetTok) = false := by simp [hNe]
      simp only [hNeFalse, hEqFalse, Bool.false_eq_true, ↓reduceIte,
                 Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at hAdmit
      omega
    · have hNeTrue : (norm draftTok != draftTok) = true := by simp [hIdem]
      simp [hNeTrue] at hAdmit

/-! ## 2. Phase-Split Masked MIMO 8x8 Dark-Slot & All-or-Nothing Whole-Row MoE Eviction -/

def mimoExtraDramBytes
    (phaseSplit sharesParent isSingleScrub : Bool)
    (alienKvBytes : Nat)
    (expertSubsetOfSpine : Bool)
    (offSpineExpertBytes : Nat) : Nat :=
  if phaseSplit then
    0
  else
    (if sharesParent || isSingleScrub then 0 else alienKvBytes) +
    (if expertSubsetOfSpine then 0 else offSpineExpertBytes)

theorem phase_split_mimo_eliminates_expert_and_kv_dram_blowup :
    mimoExtraDramBytes false false false 67108864 false 100400000 = 167508864 ∧
    (∀ (sp sc es : Bool) (akv oeb : Nat),
      mimoExtraDramBytes true sp sc akv es oeb = 0) := by
  exact ⟨by decide, fun _ _ _ _ _ => rfl⟩

structure MoeDarkRowGateResult where
  evicted          : Bool
  survivingExperts : Nat
  zeroedSlots      : Nat

def gateMoeDarkRowWholeRow (kTop offSpineCount : Nat) : MoeDarkRowGateResult :=
  if offSpineCount == 0 then
    { evicted := false, survivingExperts := kTop, zeroedSlots := 0 }
  else
    { evicted := true, survivingExperts := 0, zeroedSlots := kTop }

theorem mimo_moe_whole_row_eviction_zero_partial_corruption
    (kTop offSpineCount : Nat) :
    let r := gateMoeDarkRowWholeRow kTop offSpineCount
    (r.survivingExperts = kTop ∨ r.survivingExperts = 0) ∧
    (offSpineCount > 0 → r.evicted = true ∧ r.survivingExperts = 0 ∧ r.zeroedSlots = kTop) ∧
    (offSpineCount = 0 → r.evicted = false ∧ r.survivingExperts = kTop ∧ r.zeroedSlots = 0) := by
  dsimp only; unfold gateMoeDarkRowWholeRow
  by_cases hOff : offSpineCount = 0
  · subst hOff; simp
  · have hBeqFalse : (offSpineCount == 0) = false := by simp [hOff]
    simp [hBeqFalse, hOff]

end Kontinuum.PersistentCpsMimo.MimoDarkSlotAndQuotient
