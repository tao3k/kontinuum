-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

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

/-- Price of forcing every numerical output at suspension. Its immutable
    scalar result fits in the already retained host frame. No tool is issued. -/
def eagerCold (p : Prices) (m : Mix) := (p.common + p.residual + p.rebuild) * m.n

theorem eliminated_work (p : Prices) (m : Mix) :
    eagerCold p m = cold p m + (p.residual + p.rebuild) * (m.earlyDone + m.lateDone) := by
  simp only [eagerCold, cold, commonWork, Mix.n, Mix.reads, Nat.add_mul, Nat.mul_add]
  omega

inductive Policy where
  | cold | onRead | pin | subscribeThenDrop | subscribeThenPin | reverseLookup

/-- One unresolved history at the fence. The decision chosen there must apply
    to both late outcomes. A native reverse index may have a different fee. -/
def invoice (p : Prices) (m : Mix) (reverseFee : Nat) : Policy → Nat
  | .cold => cold p m
  | .onRead => onRead p m
  | .pin => pin p m
  | .subscribeThenDrop => onRead p m + p.notifyFee * m.n
  | .subscribeThenPin => atFence p m
  | .reverseLookup => atFence {p with notifyFee := reverseFee} m

def fixture : Mix := ⟨3,5,3,1⟩
def tariff : Prices := ⟨8,9,12,2,2,2,1⟩

/-- An exact action depending only on a published projection must be constant
    on its fibers. Applies also to provenance, read grants and receipt identity. -/
theorem hidden_outcome {World View Answer : Type} (view : World → View)
    (answer : World → Answer) {a b : World} (same : view a = view b)
    (diff : answer a ≠ answer b) : ¬ ∃ act : View → Answer, ∀ w, act (view w) = answer w := by
  rintro ⟨act, h⟩
  exact diff ((h a).symm.trans ((congrArg act same).trans (h b)))

/-- Same advertised timing, same public token blocks, different need for the
    original score. At this fence, keeping costs 4 on discharge and 6 on a
    read (including validation), dropping costs 0 and 12 respectively. -/
theorem public_shape_insufficient :
    ¬ ∃ act : Nat × Nat → Bool, ∀ need : Bool, act (64, 3) =
        decide (4 + (if need then 2 else 0) < (if need then 12 else 0 : Nat)) := by
  apply hidden_outcome (fun _ : Bool => ((64,3) : Nat × Nat))
    _ (a := false) (b := true) rfl
  decide

theorem fixture_accounts :
    eagerCold tariff fixture = 348 ∧ cold tariff fixture = 222 ∧
    onRead tariff fixture = 192 ∧ pin tariff fixture = 194 ∧
    atFence tariff fixture = 190 ∧ atFence {tariff with notifyFee := 2} fixture = 202 ∧
    atFence {tariff with notifyFee := 0} fixture = 178 := by decide

theorem best_in_menu (policy : Policy) :
    invoice tariff fixture 1 .subscribeThenPin ≤ invoice tariff fixture 1 policy := by
  cases policy <;> decide

theorem competing_hook :
    invoice tariff fixture 1 .reverseLookup = invoice tariff fixture 1 .subscribeThenPin ∧
    invoice tariff fixture 0 .reverseLookup < invoice tariff fixture 0 .subscribeThenPin := by decide

#print axioms eliminated_work
#print axioms best_in_menu
#print axioms competing_hook
#print axioms public_shape_insufficient
#print axioms least_work
#print axioms observed_exact
#print axioms release_cut
#print axioms recovery_capacity
#print axioms beats_independent
#print axioms pin_pending
#print axioms fixture_accounts

def reasoningEpochQuorumConsensusAdmissible (frozenInvariantCount : Nat)
    (subQuorumOrEquivocationAdmitted epochQuorumSealed : Bool) : Bool :=
  decide (frozenInvariantCount = 10) && (!subQuorumOrEquivocationAdmitted) && epochQuorumSealed

theorem reasoningEpochQuorumConsensusAdmissibleFailClosed (frozenInvariantCount : Nat)
    (subQuorumOrEquivocationAdmitted epochQuorumSealed : Bool)
    (h : reasoningEpochQuorumConsensusAdmissible frozenInvariantCount subQuorumOrEquivocationAdmitted epochQuorumSealed = true) :
    frozenInvariantCount = 10 ∧ subQuorumOrEquivocationAdmitted = false ∧ epochQuorumSealed = true := by
  unfold reasoningEpochQuorumConsensusAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

private def buggyEpochQuorumStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_subq_or_equiv_admit", (0, false))]
  | _ => []

private def buggyEpochQuorumSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyEpochQuorumStep

theorem backwardSearchRefutesEpochQuorumSubqOrEquivAdmit :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyEpochQuorumSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_subq_or_equiv_admit", (0, false))] },
   by rfl, rfl⟩

private def fixedEpochQuorumStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepQuorum", (1, true))]
  | _ => []

private def fixedEpochQuorumSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedEpochQuorumStep

theorem backwardSearchProvesEpochQuorumSubqOrEquivAdmitUnreachable :
    (LeanPoo.Verification.backwardSearch fixedEpochQuorumSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard reasoningEpochQuorumConsensusAdmissible 10 false true == true
#guard reasoningEpochQuorumConsensusAdmissible 10 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: reasoningEpochQuorumConsensusSafetyEntry
  proves: [
    recovery_capacity,
    beats_independent,
    pin_pending,
    eliminated_work,
    public_shape_insufficient,
    fixture_accounts,
    best_in_menu,
    competing_hook,
    reasoningEpochQuorumConsensusAdmissibleFailClosed,
    backwardSearchRefutesEpochQuorumSubqOrEquivAdmit,
    backwardSearchProvesEpochQuorumSubqOrEquivAdmitUnreachable
  ]

end Kontinuum.GraphKvRecoveryDemand
