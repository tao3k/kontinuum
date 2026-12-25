-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.StrictGateUpFusion

/-- Each input is one ordered contribution to this lane's gate/up reductions.
    Keep both accumulators private until the original reduction trees finish. -/
def paired (step : W → V → W) (s : W × W) (v : V × V) : W × W :=
  (step s.1 v.1, step s.2 v.2)

theorem ordered_pair (step : W → V → W) (xs : List (V × V)) (g u : W) :
    xs.foldl (paired step) (g,u) =
      ((xs.map Prod.fst).foldl step g, (xs.map Prod.snd).foldl step u) := by
  induction xs generalizing g u with
  | nil => rfl
  | cons v rest ih => simpa [paired, List.foldl] using ih (step g v.1) (step u v.2)

/-- Both projections have the same lane ownership, reduction and word-level
    epilogue as their reference. No reassociation or real-number law is used. -/
theorem fused_result (step : W → V → W) (xs : L → List (V × V)) (zero : W)
    (reduce : (L → W) → W) (epilogue : W → W → O) :
    epilogue (reduce fun l => ((xs l).foldl (paired step) (zero,zero)).1)
             (reduce fun l => ((xs l).foldl (paired step) (zero,zero)).2) =
    epilogue (reduce fun l => ((xs l).map Prod.fst).foldl step zero)
             (reduce fun l => ((xs l).map Prod.snd).foldl step zero) := by
  simp only [ordered_pair]

/-- Conditional accounting for the three-encoder-operation reference.
    The common result store remains. Only private projection materialization
    disappears. Units are logical FP32 buffer bytes and dispatches. -/
theorem eligible_work (eligible rows width : Nat) :
    eligible * (5 * rows * width * 4) =
      eligible * (rows * width * 4) + eligible * (16 * rows * width) ∧
    eligible * 3 = eligible + 2 * eligible := by
  constructor <;> grind

example : 64 * (16 * 1 * 17408) = 17 * 1024 * 1024 := by decide

/-- The raw strict dispatch uses BM=1,4,8 up to eight rows; each is a
    single batch tile. Larger commands use BM=8. Zero means no command. -/
def weightPasses (rows : Nat) := (rows+7)/8

theorem coalesce_passes (a b : Nat) :
    weightPasses (a+b) ≤ weightPasses a + weightPasses b ∧
    weightPasses a + weightPasses b ≤ weightPasses (a+b) + 1 := by
  unfold weightPasses
  omega

/-- The submission preserves row order and row-private effects. Global effects
    or a row waiting on another row's sampled token require a different cut. -/
theorem coalesce_rows (qualifiedRow : R → O) (a b : List R) :
    (a++b).map qualifiedRow = a.map qualifiedRow ++ b.map qualifiedRow :=
  List.map_append

example : (weightPasses 4 + weightPasses 4 - weightPasses 8) *
    (2 * 17408 * (5120 / 128) * 28) = 38993920 := by decide
example : weightPasses 4 + weightPasses 5 = weightPasses 9 := by decide

/-- Moving B into A also removes B from the incumbent's next command.
    The remaining q rows retain their wave and binding. -/
theorem two_turn_credit (q : Nat) :
    weightPasses 4 + weightPasses (4+q) =
      weightPasses 8 + weightPasses q + (if q%8 = 0 ∨ 4 < q%8 then 1 else 0) := by
  unfold weightPasses
  split <;> omega

/-- When zero through U leftover rows are possible, even one untracked row
    destroys guaranteed savings. Two traces suffice to distinguish the cases. -/
theorem guaranteed_move_with_unknown_tail (upper : Nat) :
    (∀ q ≤ upper, weightPasses 8 + weightPasses q <
      weightPasses 4 + weightPasses (4+q)) ↔ upper = 0 := by
  constructor
  · intro h
    cases upper with
    | zero => rfl
    | succ n =>
      have bad := h 1 (by omega)
      simp [weightPasses] at bad
  · intro hu q hq
    subst upper
    have : q = 0 := by omega
    subst q
    decide

/-- Relative to the first four ready rows. Both schedules can start ordinary
    decode at slot. Arrival is the independent partner's usable ready time.
    The reference has a serial decode-lane handoff at the first completion. -/
structure Service where
  slot : Nat
  firstLo : Nat
  firstHi : Nat
  secondLo : Nat
  joinedHi : Nat
  firstDue : Nat
  secondDue : Nat

def splitLower (p : Service) (arrival : Nat) :=
  max (p.slot + p.firstLo) arrival + p.secondLo

/-- Holding until t must still permit solo service on a partner no-show. -/
def safeHold (p : Service) (t : Nat) := max p.slot t + p.firstHi ≤ p.firstDue

def safePair (p : Service) (t : Nat) : Prop :=
  let finish := max p.slot t + p.joinedHi
  safeHold p t ∧ finish ≤ min p.firstDue p.secondDue ∧ finish ≤ splitLower p t

/-- A constant cutoff. Duration bounds include host preparation and publication
    on a common clock. If joinedHi ≤ secondLo the tail imposes no extra limit. -/
def lastPair (p : Service) : Nat :=
  let deadlineCut := min (p.firstDue - p.firstHi) (min p.firstDue p.secondDue - p.joinedHi)
  if p.secondLo < p.joinedHi then
    min deadlineCut (p.slot + p.firstLo + p.secondLo - p.joinedHi)
  else deadlineCut

theorem hold_window (p : Service) (t : Nat) :
    safeHold p t ↔ p.slot + p.firstHi ≤ p.firstDue ∧ t ≤ p.firstDue - p.firstHi := by
  unfold safeHold
  omega

theorem no_hold_on_tight_stream (p : Service) (t : Nat)
    (tight : p.firstDue = p.slot + p.firstHi) :
    safeHold p t ↔ t ≤ p.slot := by
  rw [hold_window, tight]
  omega

/-- Necessary and sufficient for the worst-case quote comparison. Checking
    feasibility at zero prevents truncated subtraction from granting tick zero. -/
theorem exact_pair_window (p : Service) (t : Nat) :
    safePair p t ↔ safePair p 0 ∧ t ≤ lastPair p := by
  simp only [safePair, safeHold, lastPair, splitLower, Nat.max_zero]
  split <;> omega

theorem last_pair_is_tight (p : Service) (h : safePair p 0) :
    safePair p (lastPair p) ∧ ¬safePair p (lastPair p + 1) := by
  constructor
  · exact (exact_pair_window p _).mpr ⟨h, Nat.le_refl _⟩
  · intro late
    have := ((exact_pair_window p _).mp late).2
    omega

/-- Concrete realizations of a certified envelope. For unequal row deadlines
    each cohort uses its earliest. The split reference uses the same arrival. -/
theorem pair_preserves_contract (p : Service) (t first second joined : Nat)
    (h : safePair p t) (ha : p.firstLo ≤ first) (hb : p.secondLo ≤ second)
    (hj : joined ≤ p.joinedHi) :
    max p.slot t + joined ≤ p.firstDue ∧ max p.slot t + joined ≤ p.secondDue ∧
    max p.slot t + joined ≤ max (p.slot + first) t + second := by
  simp only [safePair, splitLower] at h
  omega

/-- Even a partner ready before the reserved slot can delay the first token. -/
theorem first_penalty_without_wait (s t a j : Nat) (ht : t ≤ s) (hj : a ≤ j) :
    (max s t + j) - (s + a) = j - a := by omega

/-- Project exactly the two candidate timings. The incumbent at equal batch
    size is unobserved, so the very same record admits opposite rankings. -/
structure Timing where
  candidateSingle : Nat
  candidateBatch : Nat
  incumbentBatch : Nat

def selfTimings (t : Timing) := (t.candidateSingle, t.candidateBatch)

theorem ranking_unidentified (one batch : Nat) (h : 1 < batch) :
    ∃ a b : Timing, selfTimings a = (one,batch) ∧ selfTimings b = (one,batch) ∧
      a.candidateBatch < a.incumbentBatch ∧ b.incumbentBatch < b.candidateBatch ∧
      0 < b.incumbentBatch := by
  exact ⟨⟨one,batch,batch+1⟩, ⟨one,batch,1⟩, rfl, rfl, Nat.lt_succ_self _, h, Nat.zero_lt_one⟩

def runtimeThinkTrapGovernorAdmissible (slotCount budgetFloor stableKFloor : Nat)
    (badInputAdmitted governorSealed : Bool) : Bool :=
  decide (slotCount = 9) && decide (budgetFloor = 32) && decide (stableKFloor = 3) &&
  (!badInputAdmitted) && governorSealed

theorem runtimeThinkTrapGovernorAdmissibleFailClosed (slotCount budgetFloor stableKFloor : Nat)
    (badInputAdmitted governorSealed : Bool)
    (h : runtimeThinkTrapGovernorAdmissible slotCount budgetFloor stableKFloor badInputAdmitted governorSealed = true) :
    slotCount = 9 ∧ budgetFloor = 32 ∧ stableKFloor = 3 ∧
    badInputAdmitted = false ∧ governorSealed = true := by
  unfold runtimeThinkTrapGovernorAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1, h.1.1.1.2, h.1.1.2, h.1.2, h.2⟩

private def buggyThinkTrapStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_neg_slot_or_bad_receipt", (0, false))]
  | _ => []

private def buggyThinkTrapSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyThinkTrapStep

theorem backwardSearchRefutesThinkTrapNegSlotOrBadReceipt :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyThinkTrapSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_neg_slot_or_bad_receipt", (0, false))] },
   by rfl, rfl⟩

private def fixedThinkTrapStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepGovernorCheck", (1, true))]
  | _ => []

private def fixedThinkTrapSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedThinkTrapStep

theorem backwardSearchProvesThinkTrapNegSlotOrBadReceiptUnreachable :
    (LeanPoo.Verification.backwardSearch fixedThinkTrapSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard runtimeThinkTrapGovernorAdmissible 9 32 3 false true == true
#guard runtimeThinkTrapGovernorAdmissible 9 32 3 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: runtimeThinkTrapGovernorSafetyEntry
  proves: [
    eligible_work,
    coalesce_passes,
    two_turn_credit,
    guaranteed_move_with_unknown_tail,
    hold_window,
    no_hold_on_tight_stream,
    exact_pair_window,
    last_pair_is_tight,
    pair_preserves_contract,
    first_penalty_without_wait,
    ranking_unidentified,
    runtimeThinkTrapGovernorAdmissibleFailClosed,
    backwardSearchRefutesThinkTrapNegSlotOrBadReceipt,
    backwardSearchProvesThinkTrapNegSlotOrBadReceiptUnreachable
  ]

end Kontinuum.StrictGateUpFusion
