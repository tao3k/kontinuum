-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.GraphKvConditionalResume

/-- The sealed view has a witness. An observer can be decided before the
    selector exactly when every compatible future gives that same value. -/
theorem early_value {W V : Type} (possible : W → Prop) (observe : W → V)
    (w : W) (live : possible w) :
    (∃ v, ∀ u, possible u → observe u = v) ↔
      ∀ u, possible u → observe u = observe w := by
  constructor
  · rintro ⟨v, exactValue⟩ u hu
    exact (exactValue u hu).trans (exactValue w live).symm
  · exact fun h => ⟨_, h⟩

/-- Distinct node IDs denote distinct, authorized, deterministic unit stages.
    A prefix shared by several paths has the same producer and input binding.
    The retained prefix checkpoint can resume with its remaining ordered steps. -/
def required {W N : Type} (live : W → Prop) (path : W → List N) (late : Nat) (node : N) :=
  ∃ w, live w ∧ node ∈ (path w).take ((path w).length - late)

def serves {W N : Type} (live : W → Prop) (path : W → List N) (late : Nat) (done : N → Prop) :=
  ∀ w, live w → ∃ k, k ≤ (path w).length ∧ (path w).length-k ≤ late ∧
    ∀ v ∈ (path w).take k, done v

theorem least_preparation {W N : Type} (live : W → Prop) (path : W → List N)
    (late : Nat) (done : N → Prop) :
    serves live path late done ↔ ∀ v, required live path late v → done v := by
  constructor
  · intro h v hv
    obtain ⟨w, hw, mem⟩ := hv
    obtain ⟨k, _, hk, ready⟩ := h w hw
    exact ready v (List.take_subset_take_left (path w) (by omega) mem)
  · intro h w hw
    exact ⟨_, Nat.sub_le _ _, by omega, fun v hv => h v ⟨w, hw, hv⟩⟩

/-- Each of two distinct tails requires r unit steps before reveal. A trusted
    uniform-or-mixed answer arrives with s early slots left. To preserve the
    mixed deadline, earlier work x+y must cover 2r-s. If the answer is uniform,
    the worse of the two choices discards max x y. Balancing attains the bound. -/
theorem minimax_hedge (r s : Nat) :
    (∃ x y, x ≤ r ∧ y ≤ r ∧ 2*r ≤ x+y+s ∧ max x y = (2*r-s+1)/2) ∧
    (∀ x y : Nat, 2*r ≤ x+y+s → (2*r-s+1)/2 ≤ max x y) := by
  constructor
  · refine ⟨(2*r-s)/2, (2*r-s+1)/2, ?_, ?_, ?_, ?_⟩
    all_goals omega
  · intro x y h
    omega

inductive Shape where | zeros | mixed | ones deriving DecidableEq, Repr
def shape (members count : Nat) : Shape :=
  if count = 0 then .zeros else if count = members then .ones else .mixed

/-- Histories j have ones in addresses [0,j). Clear [0,i) with the identical
    addressed edits in either history. The resulting subset is empty iff j ≤ i.
    A delta-only maintainer which answers exactly after these suffixes must
    therefore retain distinguishable states for all m+1 starting counts. -/
theorem clear_prefix (i j : Nat) : (¬ ∃ a : Nat, i ≤ a ∧ a < j) ↔ j ≤ i := by
  constructor
  · intro empty
    by_cases h : j ≤ i
    · exact h
    · exact False.elim (empty ⟨i, by omega, by omega⟩)
  · intro h ⟨a, ha⟩
    omega

theorem maintenance_lower {S : Type} (members : Nat) (retain : Nat → S)
    (emptyAfter : S → Nat → Bool)
    (exactReport : ∀ j ≤ members, ∀ i ≤ j, emptyAfter (retain j) i = decide (j ≤ i))
    (i j : Nat) (hi : i ≤ members) (hj : j ≤ members) (same : retain i = retain j) : i = j := by
  by_cases h : i ≤ j
  · have eq := congrArg (fun s => emptyAfter s i) same
    change emptyAfter (retain i) i = emptyAfter (retain j) i at eq
    rw [exactReport i hi i (by omega), exactReport j hj i h] at eq
    simp at eq
    omega
  · have eq := congrArg (fun s => emptyAfter s j) same
    change emptyAfter (retain i) j = emptyAfter (retain j) j at eq
    rw [exactReport i hi j (by omega), exactReport j hj j (by omega)] at eq
    simp at eq
    omega

theorem count_update (others : Nat) (old newBit : Bool) :
    (others + old.toNat) - old.toNat + newBit.toNat = others + newBit.toNat := by omega

theorem mixed_bit_insufficient :
    shape 64 1 = shape 64 2 ∧ shape 64 (1-1) ≠ shape 64 (2-1) := by decide

/-- A dynamic grant or query can choose any singleton. Answering all such
    shape requests without another read distinguishes the entire bitmap. -/
theorem changing_family_lower {I S : Type} (store : (I → Bool) → S) (one : S → I → Shape)
    (ok : ∀ p i, one (store p) i = shape 1 (p i).toNat)
    (p q : I → Bool) (same : store p = store q) : p = q := by
  funext i
  have h := congrArg (fun s => one s i) same
  change one (store p) i = one (store q) i at h
  rw [ok, ok] at h
  cases hp : p i <;> cases hq : q i <;> simp_all [shape]

/-- For a certified contiguous candidate interval, a complete change index
    plus the label at the left endpoint answers the uniform-stage query. -/
theorem interval_uniform {B : Type} (binding : Nat → B) (lo hi : Nat) :
    (∀ j, lo ≤ j → j ≤ hi → binding j = binding lo) ↔
      ∀ i, lo ≤ i → i < hi → binding i = binding (i+1) := by
  constructor
  · intro uniform i hl hh
    exact (uniform i hl (by omega)).trans (uniform (i+1) (by omega) (by omega)).symm
  · intro adjacent j
    induction j with
    | zero =>
      intro hl _
      have eq : lo = 0 := by omega
      rw [eq]
    | succ j ih =>
      intro hl hh
      by_cases eq : j+1 = lo
      · exact congrArg binding eq
      · exact (adjacent j (by omega) (by omega)).symm.trans (ih (by omega) (by omega))

theorem unaffected_edge {B : Type} (binding : Nat → B) (edited i : Nat) (value : B)
    (left : i ≠ edited) (right : i+1 ≠ edited) :
    let fresh := fun j => if j = edited then value else binding j
    (fresh i ≠ fresh (i+1)) ↔ binding i ≠ binding (i+1) := by simp [left,right]

/-- Same net classification benefit. Compare against the actual native query
    bill, allowing early mixed witnesses, cached ranges and packed loads. -/
theorem interval_price (setup repairs queries queryFee native : Nat) :
    (setup + repairs) + queries*queryFee < native ↔
      setup + repairs < native - queries*queryFee := by omega

/-- Early execution uses a fully bound pure stage; the addressed late value
    still goes into the original finish function at reveal. -/
theorem resume_same {Q B P D O : Type} (label : Q → B) (stage : B → P) (finish : P → Q → D → O)
    (q : Q) (payload : D) (prepared : P) (bound : prepared = stage (label q)) :
    finish prepared q payload = finish (stage (label q)) q payload := by rw [bound]

/-- The same per-wave common costs and the same post-reveal active work.
    46 for both tails (40 compute + 6 parked slot-ticks), 28 for one. -/
def bill (waves active uniform overhead : Nat) :=
  2*waves + 6*active + 46*(waves-uniform) + 28*uniform + overhead

theorem buy_iff (waves active uniform fee : Nat) (h : uniform ≤ waves) :
    bill waves active uniform fee < bill waves active 0 0 ↔ fee < 18*uniform := by
  unfold bill
  omega

theorem index_beats_both (waves active uniform updates packed : Nat) (h : uniform ≤ waves) :
    (bill waves active uniform (64+2*updates+waves) < bill waves active 0 0 ∧
     bill waves active uniform (64+2*updates+waves) < bill waves active uniform (packed*waves)) ↔
    64+2*updates+waves < 18*uniform ∧ 64+2*updates+waves < packed*waves := by
  rw [buy_iff _ _ _ _ h]
  unfold bill
  omega

theorem witness :
    bill 12 9 0 0 = 630 ∧ bill 12 9 5 88 = 628 ∧ bill 12 9 4 88 = 646 ∧
    bill 12 9 5 24 = 564 ∧ (2*3-2+1)/2 = 2 ∧ (2*3-6+1)/2 = 0 := by decide

/-- Subscription and one authenticated cut envelope per wave. The first
    snapshot occupies eight bytes, or one byte in the sparse initial state.
    Six later point edits each fit in one addressed byte. -/
theorem wire_accounts :
    32 + 12*(32+8) = 512 ∧ 32 + 12*32 + 5 + 7*8 = 477 ∧
    32 + 12*32 + 8 + 6 = 430 ∧ 32 + 12*32 + 1 + 6 = 423 ∧
    9*(32+1+32+1) = 594 := by decide

#print axioms early_value
#print axioms least_preparation
#print axioms minimax_hedge
#print axioms clear_prefix
#print axioms maintenance_lower
#print axioms count_update
#print axioms mixed_bit_insufficient
#print axioms changing_family_lower
#print axioms interval_uniform
#print axioms unaffected_edge
#print axioms interval_price
#print axioms resume_same
#print axioms buy_iff
#print axioms index_beats_both
#print axioms witness
#print axioms wire_accounts

def compilerStratumAgentShieldAdmissible (volatileTagCount : Nat)
    (oobOrNonMonoOffAdmitted agentShieldSealed : Bool) : Bool :=
  decide (volatileTagCount = 7) && (!oobOrNonMonoOffAdmitted) && agentShieldSealed

theorem compilerStratumAgentShieldAdmissibleFailClosed (volatileTagCount : Nat)
    (oobOrNonMonoOffAdmitted agentShieldSealed : Bool)
    (h : compilerStratumAgentShieldAdmissible volatileTagCount oobOrNonMonoOffAdmitted agentShieldSealed = true) :
    volatileTagCount = 7 ∧ oobOrNonMonoOffAdmitted = false ∧ agentShieldSealed = true := by
  unfold compilerStratumAgentShieldAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

private def buggyAgentShieldStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_oob_or_nonmono_off", (0, false))]
  | _ => []

private def buggyAgentShieldSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyAgentShieldStep

theorem backwardSearchRefutesAgentShieldOobOrNonMonoOff :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyAgentShieldSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_oob_or_nonmono_off", (0, false))] },
   by rfl, rfl⟩

private def fixedAgentShieldStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepCompile", (1, true))]
  | _ => []

private def fixedAgentShieldSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedAgentShieldStep

theorem backwardSearchProvesAgentShieldOobOrNonMonoOffUnreachable :
    (LeanPoo.Verification.backwardSearch fixedAgentShieldSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard compilerStratumAgentShieldAdmissible 7 false true == true
#guard compilerStratumAgentShieldAdmissible 7 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: compilerStratumAgentShieldSafetyEntry
  proves: [
    minimax_hedge,
    clear_prefix,
    count_update,
    mixed_bit_insufficient,
    interval_price,
    buy_iff,
    index_beats_both,
    witness,
    wire_accounts,
    compilerStratumAgentShieldAdmissibleFailClosed,
    backwardSearchRefutesAgentShieldOobOrNonMonoOff,
    backwardSearchProvesAgentShieldOobOrNonMonoOffUnreachable
  ]

end Kontinuum.GraphKvConditionalResume
