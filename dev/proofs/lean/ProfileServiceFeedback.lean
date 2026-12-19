-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Lean.Data.Json
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.ProfileServiceFeedback

/-- Both coordinates refer to the same potential outcome of one interference block. -/
structure Delta where
  gain : Int
  misses : Nat
  deriving DecidableEq, Repr

def combine (a b : Delta) : Delta := ⟨a.gain + b.gain, a.misses + b.misses⟩

/-- An evidence producer must leave at least one possible joint outcome. -/
inductive Menu where
  | one (x : Delta)
  | more (x : Delta) (rest : Menu)
  deriving Repr

def Menu.items : Menu → List Delta
  | .one x => [x]
  | .more x xs => x :: xs.items

def World : List Menu → Delta → Prop
  | [], y => y = ⟨0, 0⟩
  | b :: bs, y => ∃ x ∈ b.items, ∃ z, World bs z ∧ y = combine x z

def Menu.peak (f : Delta → Int) : Menu → Int
  | .one x => f x
  | .more x xs => max (f x) (xs.peak f)

private theorem peak_spec (b : Menu) (f : Delta → Int) :
    (∀ x ∈ b.items, f x ≤ b.peak f) ∧ (∃ x ∈ b.items, f x = b.peak f) := by
  induction b with
  | one x => simp [Menu.items, Menu.peak]
  | more x xs ih =>
    obtain ⟨le, z, hz, eq⟩ := ih
    constructor
    · intro y hy
      rcases List.mem_cons.mp hy with rfl | h
      · exact Int.le_max_left ..
      · exact Int.le_trans (le _ h) (Int.le_max_right ..)
    · by_cases h : f x ≤ xs.peak f
      · exact ⟨z, List.mem_cons_of_mem _ hz, by simp [Menu.peak, Int.max_eq_right h, eq]⟩
      · exact ⟨x, List.mem_cons_self, by simp [Menu.peak, Int.max_eq_left (by omega : xs.peak f ≤ f x)]⟩

def totalPeak (f : Delta → Int) (bs : List Menu) := (bs.map (Menu.peak f)).sum

private theorem totalPeak_spec (f : Delta → Int) (zero : f ⟨0,0⟩ = 0)
    (add : ∀ a b, f (combine a b) = f a + f b) (bs : List Menu) :
    (∀ y, World bs y → f y ≤ totalPeak f bs) ∧
      (∃ y, World bs y ∧ f y = totalPeak f bs) := by
  induction bs with
  | nil => exact ⟨fun y h => by rw [show y = ⟨0,0⟩ from h, zero]; exact Int.le_refl 0,
                   ⟨_, rfl, zero⟩⟩
  | cons b bs ih =>
    obtain ⟨ub, x, hx, px⟩ := peak_spec b f
    obtain ⟨ur, z, hz, pz⟩ := ih
    constructor
    · intro y ⟨u, hu, v, hv, eq⟩
      rw [eq, add]
      exact Int.add_le_add (ub _ hu) (ur _ hv)
    · exact ⟨_, ⟨x, hx, z, hz, rfl⟩, by simp [add, px, pz, totalPeak]⟩

def passes (fee cap : Nat) (x : Delta) := (fee : Int) < x.gain ∧ x.misses ≤ cap
def gainFloor (bs : List Menu) := -totalPeak (fun x => -x.gain) bs
def harmCeiling (bs : List Menu) := totalPeak (fun x => (x.misses : Int)) bs

/-- The extrema may have different witnesses. Each one must pass its own guard. -/
theorem adoption_exact (bs : List Menu) (fee cap : Nat) :
    (∀ x, World bs x → passes fee cap x) ↔
    (fee : Int) < gainFloor bs ∧ harmCeiling bs ≤ cap := by
  obtain ⟨gl, x, hx, gx⟩ := totalPeak_spec (fun d => -d.gain)
    (by decide) (by intro a b; simp [combine, Int.neg_add]) bs
  obtain ⟨hu, y, hy, my⟩ := totalPeak_spec (fun d => (d.misses : Int))
    rfl (by intro a b; simp [combine]) bs
  unfold gainFloor harmCeiling passes
  constructor
  · intro h
    have h₁ := (h x hx).1
    have h₂ := (h y hy).2
    omega
  · intro ⟨l,u⟩ d hd
    have h₁ := gl d hd
    have h₂ := hu d hd
    omega

def better : Option Int → Option Int → Option Int
  | none, b => b
  | a, none => a
  | some a, some b => some (max a b)

def beats (a : Option Int) (floor : Int) : Prop := ∃ k, a = some k ∧ floor < k

private theorem beats_better (a b : Option Int) (floor : Int) :
    beats (better a b) floor ↔ beats a floor ∨ beats b floor := by
  cases a <;> cases b <;> simp [beats, better] <;> omega

def bestOf (values : List (Option Int)) := values.foldr better none

private theorem beats_bestOf (xs : List (Option Int)) (floor : Int) :
    beats (bestOf xs) floor ↔ ∃ x ∈ xs, beats x floor := by
  induction xs with
  | nil => simp [bestOf, beats]
  | cons a xs ih =>
    change beats (better a (bestOf xs)) floor ↔ _
    rw [beats_better, ih]
    simp [List.mem_cons, or_and_right, exists_or]

def extend (tailBest : Nat → Option Int) (cap : Nat) (x : Delta) :=
  if x.misses ≤ cap then (tailBest (cap - x.misses)).map (x.gain + ·) else none

/-- DP cell with remaining protected misses as its index. Quint materializes these rows. -/
def best : List Menu → Nat → Option Int
  | [], _ => some 0
  | b :: bs, cap => bestOf (b.items.map (extend (best bs) cap))

private theorem beats_extend (t : Nat → Option Int) (cap : Nat) (x : Delta) (f : Int) :
    beats (extend t cap x) f ↔ x.misses ≤ cap ∧ beats (t (cap-x.misses)) (f-x.gain) := by
  by_cases h : x.misses ≤ cap
  · cases e : t (cap - x.misses) <;> simp [extend, beats, h, e] <;> omega
  · simp [extend, beats, h]

theorem feasible_gain_exact (bs : List Menu) (cap : Nat) (f : Int) :
    beats (best bs cap) f ↔ ∃ y, World bs y ∧ y.misses ≤ cap ∧ f < y.gain := by
  induction bs generalizing cap f with
  | nil => simp [best, beats, World]
  | cons b bs ih =>
    rw [best, beats_bestOf]
    constructor
    · intro ⟨o, ho, high⟩
      obtain ⟨x, hx, rfl⟩ := List.mem_map.mp ho
      obtain ⟨fits, useful⟩ := (beats_extend ..).mp high
      obtain ⟨z, hz, hcap, hgain⟩ := (ih ..).mp useful
      exact ⟨combine x z, ⟨x, hx, z, hz, rfl⟩, by dsimp [combine]; omega,
             by dsimp [combine]; omega⟩
    · intro ⟨_, ⟨x, hx, z, hz, rfl⟩, hcap, hgain⟩
      dsimp [combine] at hcap hgain
      refine ⟨_, List.mem_map.mpr ⟨x, hx, rfl⟩, (beats_extend ..).mpr ⟨by omega, (ih ..).mpr ?_⟩⟩
      exact ⟨z, hz, by omega, by omega⟩

theorem rejection_exact (bs : List Menu) (fee cap : Nat) :
    (¬ beats (best bs cap) fee) ↔ ∀ y, World bs y → ¬ passes fee cap y := by
  rw [feasible_gain_exact]
  constructor
  · intro none y hy ⟨hg, hm⟩
    exact none ⟨y, hy, hm, hg⟩
  · intro reject ⟨y, hy, hm, hg⟩
    exact reject y hy ⟨hg, hm⟩

theorem stable_under_refinement {old new : List Menu} (narrow : ∀ x, World new x → World old x)
    (p : Delta → Prop) (settled : ∀ x, World old x → p x) :
    ∀ x, World new x → p x := fun x h => settled x (narrow x h)

/-- The clock origin is the previous qualified delivery in this stream. -/
theorem next_delivery_bound (lastSeen budget now queued chunk finish actual : Nat)
    (gate : now + queued + chunk + finish ≤ lastSeen + budget)
    (bound : actual ≤ now + queued + chunk + finish) : actual ≤ lastSeen + budget := by omega

/-- Logged arms: incumbent(A) and trial(B). Entries are utility on two fixed episodes. -/
structure Potential where
  baseA : Int
  trialA : Int
  baseB : Int
  trialB : Int

def observed (w : Potential) := (w.baseA, w.trialB)
def gain (w : Potential) := w.trialA + w.trialB - w.baseA - w.baseB

theorem one_arm_is_ambiguous : ∃ left right, observed left = observed right ∧
    gain left = 1 ∧ gain right = -1 := by
  exact ⟨⟨1,1,0,1⟩, ⟨1,0,1,1⟩, rfl, rfl, rfl⟩

/-- The observer must include every cost, clock and scheduling-visible successor
    used by the trial. External inputs include arrivals, tool results and device noise. -/
def runPolicy (step : σ → ε → α → σ × ρ) (policy : σ → ε → α) :
    σ → List ε → σ × List ρ
  | s, [] => (s, [])
  | s, e :: es =>
    let (next, receipt) := step s e (policy s e)
    let (last, rest) := runPolicy step policy next es
    (last, receipt :: rest)

def sameDispatch (step : σ → ε → α → σ × ρ) (a b : σ → ε → α) :
    σ → List ε → Prop
  | _, [] => True
  | s, e :: es => a s e = b s e ∧ sameDispatch step a b (step s e (a s e)).1 es

theorem dispatch_equivalence (step : σ → ε → α → σ × ρ) (a b : σ → ε → α)
    (s : σ) (es : List ε) (agree : sameDispatch step a b s es) :
    runPolicy step a s es = runPolicy step b s es := by
  induction es generalizing s with
  | nil => rfl
  | cons e es ih =>
    obtain ⟨here, tail⟩ := agree
    simpa only [runPolicy, ← here] using
      congrArg (fun result : σ × List ρ => (result.1, (step s e (a s e)).2 :: result.2))
        (ih _ tail)

/-- An independently certified ceiling for this regime eliminates every cap
    above it in one step, if the cap enters the full action only via this clamp. -/
theorem saturated_caps (limit a b ceiling : Nat) (bounded : limit ≤ ceiling)
    (ha : ceiling ≤ a) (hb : ceiling ≤ b) : min a limit = min b limit := by omega

/-! ## Live Code-Bound Contract (`profiles/inference/headroom-overclock.ss`) -/

def overclockBudgetAdmitted (ramMib usablePct floorMib pctSum : Nat) (geomOk : Bool) : Bool :=
  decide (ramMib > 0 ∧ 1 ≤ usablePct ∧ usablePct ≤ 100 ∧
          floorMib > 0 ∧ floorMib ≤ (ramMib * usablePct) / 100 ∧
          pctSum ≤ 100 ∧ geomOk = true)

theorem five_lane_floor_div_conserves_headroom
    (hdr p1 p2 p3 p4 p5 : Nat) (hSum : p1 + p2 + p3 + p4 + p5 ≤ 100) :
    (hdr * p1) / 100 + (hdr * p2) / 100 + (hdr * p3) / 100 +
    (hdr * p4) / 100 + (hdr * p5) / 100 ≤ hdr := by
  have hDist : hdr * p1 + hdr * p2 + hdr * p3 + hdr * p4 + hdr * p5 =
      hdr * (p1 + p2 + p3 + p4 + p5) := by
    simp only [Nat.mul_add, Nat.add_assoc]
  have hLe : hdr * (p1 + p2 + p3 + p4 + p5) ≤ hdr * 100 :=
    Nat.mul_le_mul_left hdr hSum
  omega

theorem over_100_ram_pct_or_bad_geometry_rejected
    (ramMib usablePct floorMib pctSum : Nat) :
    (usablePct > 100 → overclockBudgetAdmitted ramMib usablePct floorMib pctSum true = false) ∧
    overclockBudgetAdmitted ramMib usablePct floorMib pctSum false = false := by
  constructor
  · intro hGt
    unfold overclockBudgetAdmitted
    simp only [decide_eq_false_iff_not]
    omega
  · simp [overclockBudgetAdmitted]

private def buggyOverclockStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (24576, 24574, false) => [("bindAndActuate", (26624, 26624, false))]
  | (26624, 26624, false) => [("rejectInvalidPolicyOrGeometry", (26624, 26620, false))]
  | (26624, 26620, false) => [("buggy_over_100_ram_pct_and_negative_geometry_budget", (49088, 52000, true))]
  | _ => []

private def buggyOverclockSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (24576, 24574, false))
    [(24576, 24574, false), (26624, 26624, false), (26624, 26620, false), (49088, 52000, true)]
    buggyOverclockStep

theorem backward_search_refutes_overclock_budget_bypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyOverclockSys [(49088, 52000, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 3 := by
  refine ⟨{ initial := (24576, 24574, false)
          , steps := [("bindAndActuate", (26624, 26624, false)),
                      ("rejectInvalidPolicyOrGeometry", (26624, 26620, false)),
                      ("buggy_over_100_ram_pct_and_negative_geometry_budget", (49088, 52000, true))] },
          by native_decide, rfl⟩

private def fixedOverclockStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (24576, 24574, false) => [("bindAndActuate", (26624, 26624, false))]
  | (26624, 26624, false) => [("rejectInvalidPolicyOrGeometry", (26624, 26620, false))]
  | (26624, 26620, false) => [("rejectInvalidPolicyOrGeometry", (26624, 26620, false))]
  | _ => []

private def fixedOverclockSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (24576, 24574, false))
    [(24576, 24574, false), (26624, 26624, false), (26624, 26620, false), (49088, 52000, true)]
    fixedOverclockStep

theorem backward_search_fixed_overclock_exhausts :
    (LeanPoo.Verification.backwardSearch fixedOverclockSys [(49088, 52000, true)] 6 32).isRefuted = false :=
  rfl

private def exportedOverclockAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggyOverclockSys [(49088, 52000, true)] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("headroomMib", Lean.Json.num s.1),
           ("allocMib", Lean.Json.num s.2.1),
           ("unsafeBudget", Lean.Json.bool s.2.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedOverclockAttackJson).isOk == true
#guard (exportedOverclockAttackJson.splitOn "buggy_over_100_ram_pct_and_negative_geometry_budget").length > 1

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  headroomOverclockPolicySafetyEntry
  proves: [saturated_caps,
           five_lane_floor_div_conserves_headroom,
           over_100_ram_pct_or_bad_geometry_rejected,
           backward_search_refutes_overclock_budget_bypass,
           backward_search_fixed_overclock_exhausts]

end Kontinuum.ProfileServiceFeedback
