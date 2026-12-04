-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace Kontinuum.GraphKvRecoveryDemand

variable {Node Value Page : Type}

/-- The caller seals the actual mandatory operands of each primitive, demanded
    results, and readable donors already qualified for this version and observer. -/
inductive Work (parent : Node → Node → Prop) (want donor : Node → Prop) : Node → Prop where
  | root {n} : want n → ¬ donor n → Work parent want donor n
  | operand {n p} : Work parent want donor n → parent p n → ¬ donor p →
      Work parent want donor p

def Feasible (parent : Node → Node → Prop) (want donor eval : Node → Prop) :=
  (∀ n, want n → donor n ∨ eval n) ∧
  (∀ n p, eval n → parent p n → donor p ∨ eval p)

/-- Unique least set by inclusion in the original primitive language, even with
    converging paths. It also minimizes any additive nonnegative node charge. -/
theorem least_work (parent : Node → Node → Prop) (want donor : Node → Prop) :
    Feasible parent want donor (Work parent want donor) ∧
    ∀ eval, Feasible parent want donor eval → ∀ n, Work parent want donor n → eval n := by
  classical
  constructor
  · constructor
    · intro n h
      by_cases d : donor n
      · exact Or.inl d
      · exact Or.inr (.root h d)
    · intro n p h hp
      by_cases d : donor p
      · exact Or.inl d
      · exact Or.inr (.operand h hp d)
  · intro eval ok n h
    induction h with
    | root w d => exact (ok.1 _ w).resolve_left d
    | operand _ edge d ih => exact (ok.2 _ _ ih edge).resolve_left d

/-- At a fixed numerical binding with exact donor reads and the original
    instruction at every scheduled node, every observed result equals cold. -/
theorem observed_exact (parent : Node → Node → Prop) (dag : WellFounded parent)
    (want donor eval : Node → Prop) (ok : Feasible parent want donor eval)
    (actual cold : Node → Value) (hit : ∀ n, donor n → actual n = cold n)
    (step : ∀ n, eval n → (∀ p, parent p n → actual p = cold p) → actual n = cold n) :
    ∀ n, want n → actual n = cold n := by
  have agrees : ∀ n, donor n ∨ eval n → actual n = cold n := by
    intro n
    induction n using dag.induction with
    | h n ih =>
      intro reason
      rcases reason with d | e
      · exact hit n d
      · exact step n e (fun p hp => ih p hp (ok.2 n p e hp))
  exact fun n w => agrees n (ok.1 n w)

/-- A recipe includes all durable inputs, authority and effect receipts.
    This characterization concerns freeing a whole proposed set at this cut. -/
def CanDrop {Recipe : Type} (usable : Recipe → Prop) (support : Recipe → Page → Prop)
    (held victim : Page → Prop) :=
  ∃ k, usable k ∧ ∀ p, victim p → ¬ (held p ∨ support k p)

theorem release_cut {Recipe : Type} (usable : Recipe → Prop) (support : Recipe → Page → Prop)
    (held victim : Page → Prop) :
    CanDrop usable support held victim ↔
    (∀ p, victim p → ¬ held p) ∧ ∃ k, usable k ∧ ∀ p, victim p → ¬ support k p := by
  constructor
  · rintro ⟨k, ok, free⟩
    exact ⟨fun p v h => free p v (.inl h), k, ok, fun p v h => free p v (.inr h)⟩
  · rintro ⟨idle, k, ok, spare⟩
    exact ⟨k, ok, fun p v => fun h => h.elim (idle p v) (spare p v)⟩

/-- The cut and later private workspace must both fit the pool. Occupancies
    are cardinalities of physical unions. Scratch pages here are fresh. -/
theorem recovery_capacity (occupied scratch cap : Nat) :
    (∃ reserved, scratch ≤ reserved ∧ occupied + reserved ≤ cap) ↔
    occupied + scratch ≤ cap := by
  constructor
  · rintro ⟨_, _, _⟩
    omega
  · intro h
    exact ⟨scratch, Nat.le_refl _, h⟩

/-- Counts of early need, early discharge, late need, late discharge. A governor
    sees the outcome only at its event. A pending fence sees neither late label. -/
structure Mix where
  earlyNeed : Nat
  earlyDone : Nat
  lateNeed : Nat
  lateDone : Nat

def Mix.n (m : Mix) := m.earlyNeed + m.earlyDone + m.lateNeed + m.lateDone
def Mix.late (m : Mix) := m.lateNeed + m.lateDone
def Mix.reads (m : Mix) := m.earlyNeed + m.lateNeed

structure Prices where
  common : Nat
  residual : Nat
  rebuild : Nat
  checkRead : Nat
  claim : Nat
  rent : Nat
  notifyFee : Nat

def commonWork (p : Prices) (m : Mix) := p.common * m.n + p.residual * m.reads
def cold (p : Prices) (m : Mix) := commonWork p m + p.rebuild * m.reads
def onRead (p : Prices) (m : Mix) :=
  commonWork p m + p.checkRead * m.earlyNeed + p.rebuild * m.lateNeed
def pin (p : Prices) (m : Mix) :=
  commonWork p m + p.checkRead * m.reads + p.claim * m.n + p.rent * m.late
def atFence (p : Prices) (m : Mix) :=
  commonWork p m + p.checkRead * m.reads + p.notifyFee * m.n + (p.claim + p.rent) * m.late

theorem beats_independent (p : Prices) (m : Mix) :
    atFence p m < min (pin p m) (onRead p m) ↔
    (p.notifyFee * m.n < p.claim * (m.earlyNeed + m.earlyDone)) ∧
    (p.notifyFee * m.n + (p.claim + p.rent) * m.late + p.checkRead * m.lateNeed <
      p.rebuild * m.lateNeed) := by
  simp only [Nat.lt_min, atFence, pin, onRead, Mix.n, Mix.reads, Mix.late, Nat.mul_add, Nat.add_mul]
  omega

/-- Conditional on reaching the fence with an unresolved observer. Given
    a calibrated late-read fraction a/b, both continuations have the same
    information. The subscription is already paid. No independence assumed. -/
theorem pin_pending (p : Prices) (a b : Nat) :
    (p.claim + p.rent) * b + (p.residual + p.checkRead) * a <
      (p.residual + p.rebuild) * a ↔
    (p.claim + p.rent) * b + p.checkRead * a < p.rebuild * a := by
  simp only [Nat.add_mul]
  omega

def fixture : Mix := ⟨3,5,3,1⟩
def tariff : Prices := ⟨8,9,12,2,2,2,1⟩

theorem fixture_accounts :
    8*12 + (9+12)*12 = 348 ∧ cold tariff fixture = 222 ∧
    onRead tariff fixture = 192 ∧ pin tariff fixture = 194 ∧
    atFence tariff fixture = 190 ∧ atFence {tariff with notifyFee := 2} fixture = 202 ∧
    atFence {tariff with notifyFee := 0} fixture = 178 := by decide

#print axioms least_work
#print axioms observed_exact
#print axioms release_cut
#print axioms recovery_capacity
#print axioms beats_independent
#print axioms pin_pending
#print axioms fixture_accounts
end Kontinuum.GraphKvRecoveryDemand
