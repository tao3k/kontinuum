-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import LeanPoo.Functional.ComponentPublication
import LeanPoo.Functional.TransformationResources

namespace Kontinuum.PrefillService
open LeanPoo.Functional.ComponentPublication
open LeanPoo.Functional.Transformation

/-- A checked singleton prefill of one input followed by the reserved B decode.
    The available slack is net of existing queue work. Costs include delivery. -/
structure SoloWindow where
  prefill : ResourceContract
  decode : ResourceContract
  size : Nat
  slack : Nat

def Fits (w : SoloWindow) : Prop := (w.prefill.compose w.decode).cost.apply w.size ≤ w.slack
instance (w : SoloWindow) : Decidable (Fits w) := inferInstanceAs (Decidable (_ ≤ _))

theorem fits_iff (w : SoloWindow) : Fits w ↔
    w.prefill.cost.apply w.size + w.decode.cost.apply (w.prefill.size.apply w.size) ≤ w.slack := by
  simp [Fits, resource_compose_cost]

structure Offer where
  mixed : Nat  -- largest currently admitted, timely A chunk alongside B, or zero
  solo : Option SoloWindow  -- present only for a current legal, writable A singleton

def soloOK (o : Offer) : Bool := o.solo.any (fun w => decide (Fits w))
def opportunity (remaining : Nat) (o : Offer) : Prop :=
  (0 < o.mixed ∧ o.mixed ≤ remaining) ∨ soloOK o = true

structure Ledger where
  epoch : Nat
  remaining : Nat
  skipped : Nat
  bServed : Nat
  deriving DecidableEq, Repr

inductive Grant where
  | withB (a : Nat)
  | onlyA
  deriving DecidableEq

def choose (d : Nat) (s : Ledger) (o : Offer) : Grant :=
  if s.remaining = 0 then .withB 0
  else if 0 < o.mixed ∧ o.mixed ≤ s.remaining then .withB o.mixed
  else if d ≤ s.skipped ∧ soloOK o = true then .onlyA else .withB 0

def applyGrant (d : Nat) (s : Ledger) : Grant → Ledger
  | .withB 0 => ⟨s.epoch+1, s.remaining, if s.remaining = 0 then 0 else min d (s.skipped+1), s.bServed+1⟩
  | .withB (k+1) => ⟨s.epoch+1, s.remaining-(k+1), 0, s.bServed+1⟩
  | .onlyA => ⟨s.epoch+1, s.remaining-1, 0, s.bServed⟩

def advance (d : Nat) (s : Ledger) (o : Offer) := applyGrant d s (choose d s o)

/-- The command ledger advances once on successful retirement. Only accepted
    rounds enter the service clock. Duplicate or refused receipts do not age A. -/
def commit (d : Nat) (expected current : Ledger) (o : Offer) (ok : Bool) :=
  install expected current (advance d expected o) ok

theorem stale_round (d : Nat) (old cur : Ledger) (o : Offer) (ok : Bool) (h : cur ≠ old) :
    commit d old cur o ok = ⟨cur,false⟩ := stale _ _ _ _ h
theorem refused_round (d : Nat) (old cur : Ledger) (o : Offer) :
    commit d old cur o false = ⟨cur,false⟩ := refused _ _ _

theorem epoch_advance (d : Nat) (s : Ledger) (o : Offer) :
    (advance d s o).epoch = s.epoch + 1 := by
  unfold advance
  cases choose d s o with
  | withB k => cases k <;> rfl
  | onlyA => rfl

theorem duplicate_round (d : Nat) (s : Ledger) (o : Offer) :
    commit d s (commit d s s o true).head o true = ⟨advance d s o,false⟩ := by
  apply competing
  intro eq
  have h := epoch_advance d s o
  rw [eq] at h
  omega

variable (d : Nat) (start : Ledger) (offers : Nat → Offer)

def state : Nat → Ledger
  | 0 => start
  | n+1 => let s := state n; (commit d s s (offers n) true).head

local notation "S" => state d start offers

theorem next (n : Nat) : S (n+1) = advance d (S n) (offers n) := by
  simp [state,commit,install]

/-- Even an infinite B stream can leave all three A inputs pending. -/
theorem no_opportunities (n : Nat) :
    let s := state d start (fun _ => ⟨0,none⟩) n
    s.remaining = start.remaining ∧ s.bServed = start.bServed + n := by
  induction n with
  | zero => simp [state]
  | succ n ih =>
    dsimp only at ih ⊢
    rw [next]
    simp [advance, choose, soloOK, applyGrant, ih.1, ih.2, Nat.add_assoc]

theorem facts (d : Nat) (s : Ledger) (o : Offer) :
    let z := advance d s o
    z.remaining ≤ s.remaining ∧ s.bServed ≤ z.bServed ∧
    (s.bServed = z.bServed → z.skipped = 0) ∧
    (0 < s.remaining → z.remaining = s.remaining →
      z.skipped = min d (s.skipped+1) ∧ (d ≤ s.skipped → ¬ opportunity s.remaining o)) := by
  simp only [advance,choose]
  split
  · simp_all [applyGrant]
  split
  · cases h : o.mixed with
    | zero => omega
    | succ k => simp [applyGrant]; omega
  split <;> simp_all [applyGrant,opportunity] <;> omega

theorem freshB (d : Nat) (s : Ledger) (o : Offer) (hd : 0 < d) (h : s.skipped = 0) :
    s.bServed < (advance d s o).bServed := by
  simp only [advance,choose]
  split
  · simp [applyGrant]
  split
  · cases o.mixed <;> simp [applyGrant]
  simp [h, Nat.not_le.mpr hd, applyGrant]

/-- Every two successful service rounds contain a B token, from every offset. -/
theorem recurringB (hd : 0 < d) (t n : Nat) :
    (S t).bServed + n ≤ (S (t+2*n)).bServed := by
  induction n with
  | zero => simp
  | succ n ih =>
    let i := t + 2*n
    have h₁ := facts d (S i) (offers i)
    have h₂ := facts d (S (i+1)) (offers (i+1))
    rw [← next] at h₁ h₂
    have hstep : (S i).bServed < (S (i+1+1)).bServed := by
      by_cases h : (S i).bServed = (S (i+1)).bServed
      · have hf := freshB d (S (i+1)) (offers (i+1)) hd (h₁.2.2.1 h)
        rw [← next] at hf
        omega
      · omega
    change (S t).bServed + n ≤ (S i).bServed at ih
    rw [show t + 2*(n+1) = i+1+1 by dsimp [i]; omega]
    omega

theorem stall (t k : Nat) (h : 0 < (S t).remaining) :
    (S (t+k)).remaining ≤ (S t).remaining ∧
    ((S (t+k)).remaining = (S t).remaining → min d k ≤ (S (t+k)).skipped) := by
  induction k with
  | zero => simp
  | succ k ih =>
    have hs := facts d (S (t+k)) (offers (t+k))
    rw [← next] at hs
    rw [show t + (k+1) = t+k+1 by omega]
    constructor
    · exact Nat.le_trans hs.1 ih.1
    · intro eq
      have same : (S (t+k)).remaining = (S t).remaining := by omega
      have age := ih.2 same
      have stepAge := (hs.2.2.2 (by omega) (by omega)).1
      omega

theorem dropAtOffer (t k : Nat) (h : 0 < (S t).remaining)
    (due : d ≤ k) (ho : (S (t+k)).remaining = 0 ∨ opportunity (S (t+k)).remaining (offers (t+k))) :
    (S (t+k+1)).remaining < (S t).remaining := by
  have wait := stall d start offers t k h
  have hs := facts d (S (t+k)) (offers (t+k))
  rw [← next] at hs
  apply Nat.lt_of_not_ge
  intro hn
  have eq : (S (t+k)).remaining = (S t).remaining := by omega
  have age := wait.2 eq
  rcases ho with hz | ho
  · omega
  exact (hs.2.2.2 (by omega) (by omega)).2 (by omega) ho

/-- An opportunity is a feasible *offer*, before scheduling. It may arrive
    arbitrarily late. Age stays saturated across B-only rounds. -/
theorem eventuallyA (recurs : ∀ t, ∃ u, t ≤ u ∧ ((S u).remaining = 0 ∨ opportunity (S u).remaining (offers u))) (t : Nat) :
    ∃ v, t ≤ v ∧ (S v).remaining = 0 := by
  generalize hr : (S t).remaining = left
  induction left using Nat.strongRecOn generalizing t with
  | ind left ih =>
    by_cases done : left = 0
    · exact ⟨t, Nat.le_refl _, by omega⟩
    obtain ⟨u,hu,ho⟩ := recurs (t+d)
    obtain ⟨k,rfl⟩ := Nat.exists_eq_add_of_le (show t ≤ u by omega)
    have less := dropAtOffer d start offers t k (by omega) (by omega) ho
    obtain ⟨v,hv,hz⟩ := ih _ (hr ▸ less) (t+k+1) rfl
    exact ⟨v,by omega,hz⟩

/-- With an offer in each W-round window, N remaining inputs finish within
    N*(D+W) successful rounds. This is a dispatch bound, not wall time. -/
theorem boundedA (w : Nat)
    (supply : ∀ t, ∃ j, j < w ∧ ((S (t+j)).remaining = 0 ∨ opportunity (S (t+j)).remaining (offers (t+j)))) (t : Nat) :
    ∃ v, t ≤ v ∧ v ≤ t + (S t).remaining * (d+w) ∧ (S v).remaining = 0 := by
  generalize hr : (S t).remaining = left
  induction left using Nat.strongRecOn generalizing t with
  | ind left ih =>
    by_cases done : left = 0
    · exact ⟨t, Nat.le_refl _, by omega, by omega⟩
    obtain ⟨j,hj,ho⟩ := supply (t+d)
    simp only [Nat.add_assoc] at ho
    have less := dropAtOffer d start offers t (d+j) (by omega) (by omega) ho
    let u := t+(d+j)+1
    have hl : (S u).remaining + 1 ≤ left := by dsimp [u]; omega
    obtain ⟨v,hu,hv,hz⟩ := ih (S u).remaining (by omega) u rfl
    have hb := Nat.mul_le_mul_right (d+w) hl
    rw [Nat.add_mul, Nat.one_mul] at hb
    have ut : t ≤ u := by dsimp [u]; omega
    have uw : u ≤ t + (d+w) := by dsimp [u]; omega
    exact ⟨v, by omega, by omega, hz⟩

/-- Finite-horizon version: the allocator need only reserve through completion
    of this suffix, even if B's complete stream would outgrow the arena. -/
theorem finishWithin (w horizon : Nat)
    (supply : ∀ u, u+w ≤ horizon → ∃ j, j < w ∧
      ((S (u+j)).remaining = 0 ∨ opportunity (S (u+j)).remaining (offers (u+j)))) (t : Nat)
    (headroom : t + (S t).remaining * (d+w) ≤ horizon) :
    ∃ v, t ≤ v ∧ v ≤ horizon ∧ (S v).remaining = 0 := by
  generalize hr : (S t).remaining = left at headroom ⊢
  induction left using Nat.strongRecOn generalizing t with
  | ind left ih =>
    by_cases done : left = 0
    · exact ⟨t, by omega, by omega, by omega⟩
    have hunit := Nat.mul_le_mul_right (d+w) (show 1 ≤ left by omega)
    rw [Nat.one_mul] at hunit
    obtain ⟨j,hj,ho⟩ := supply (t+d) (by omega)
    simp only [Nat.add_assoc] at ho
    have less := dropAtOffer d start offers t (d+j) (by omega) (by omega) ho
    let u := t+(d+j)+1
    have hl : (S u).remaining + 1 ≤ left := by dsimp [u]; omega
    have hb := Nat.mul_le_mul_right (d+w) hl
    rw [Nat.add_mul, Nat.one_mul] at hb
    have uw : u ≤ t+(d+w) := by dsimp [u]; omega
    have ut : t ≤ u := by dsimp [u]; omega
    obtain ⟨v,hv,hend,hz⟩ := ih (S u).remaining (by omega) u rfl (by omega)
    exact ⟨v,by omega,hend,hz⟩


end Kontinuum.PrefillService
