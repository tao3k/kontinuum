-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import Lean.Data.Json
import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.EntropyBranchGovernor

open LeanPoo.C4
open LeanPoo.Proof

private def governorStageGraph : Graph := ⟨[
  ⟨"EntropyNomination",  [],                                      true⟩,
  ⟨"BudgetLedger",       [["EntropyNomination"]],                 false⟩,
  ⟨"NoisyReceiptPolicy", [["BudgetLedger"]],                      false⟩,
  ⟨"ReturnDecisionGate", [["NoisyReceiptPolicy"]],                false⟩
]⟩

private def governorStageOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard governorStageOrder governorStageGraph "ReturnDecisionGate" ==
  some ["ReturnDecisionGate", "NoisyReceiptPolicy", "BudgetLedger", "EntropyNomination"]

theorem governor_c4_stage_order_nodup (g : Graph) (root : String) (o : VerifiedOrder g root) :
    o.output.Nodup :=
  o.nodup

inductive GovernorLedgerSlot where
  | budgetCap
  | reservedWork
  | receiptEpoch
  deriving DecidableEq

def governorLedgerSlotTy : GovernorLedgerSlot → Type
  | .budgetCap    => Nat
  | .reservedWork => Nat
  | .receiptEpoch => Nat

def governorReservePatch (nextRes : Nat) : Patch GovernorLedgerSlot governorLedgerSlotTy :=
  Patch.setMany [⟨GovernorLedgerSlot.reservedWork, nextRes⟩]

theorem governor_reserve_patch_preserves_cap
    (st : State GovernorLedgerSlot governorLedgerSlotTy) (nextRes : Nat) :
    (governorReservePatch nextRes).apply st .budgetCap = st .budgetCap := by
  have ht := Patch.setMany_touched
    (updates := ([⟨GovernorLedgerSlot.reservedWork, nextRes⟩] : List (Sigma governorLedgerSlotTy)))
  apply (governorReservePatch nextRes).frame
  unfold governorReservePatch; rw [ht]; simp

theorem governor_batch_composeAll_eq_foldl
    (obj : ProofObject GovernorLedgerSlot governorLedgerSlotTy)
    (ps : List (Patch GovernorLedgerSlot governorLedgerSlotTy)) :
    append obj (Patch.composeAll ps) = ps.foldl append obj :=
  append_composeAll obj ps


/-- For nonnegative integer token masses n with positive sum N, Shannon
H > u/v iff N^(v*N) > 2^(u*N) * (product n^n)^v. The 0^0 factor is 1.
This models a strict nomination gate on the supplied distribution. -/
def aboveEntropy (bins : List Nat) (u v : Nat) : Bool :=
  let n := bins.sum
  decide (0 < n ∧ 0 < v ∧ 2^(u*n) * ((bins.map (fun k => k^k)).prod)^v < n^(v*n))

theorem entropy_edges :
    aboveEntropy [1,1] 1 2 = true ∧ aboveEntropy [1,1] 1 1 = false ∧
    aboveEntropy [3,1,0] 1 2 = true ∧ aboveEntropy [9,1] 1 2 = false ∧
    aboveEntropy [0,0] 0 1 = false ∧ aboveEntropy [1,1] 0 0 = false := by decide

structure Ledger where
  cap : Nat
  charged : Nat
  reserved : Nat
  pageCap : Nat
  heldPages : Nat
  deriving DecidableEq

structure Quote where
  setup : Nat
  decode : Nat
  check : Nat
  retire : Nat
  extraPages : Nat
  deriving DecidableEq

def Quote.work (q : Quote) := q.setup + q.decode + q.check + q.retire
def fits (b : Ledger) (q : Quote) : Prop :=
  b.charged + b.reserved + q.work ≤ b.cap ∧ b.heldPages + q.extraPages ≤ b.pageCap

theorem paid_within_cap (b : Ledger) (q : Quote) (ok : fits b q)
    (actual peak : Nat) (workBound : actual ≤ q.work) (pageBound : peak ≤ q.extraPages) :
    b.charged + b.reserved + actual ≤ b.cap ∧ b.heldPages + peak ≤ b.pageCap := by
  obtain ⟨h,k⟩ := ok
  omega

/-- All plans are evaluated on the same conditional distribution of futures.
The Boolean labels are final verified success by the horizon under each
resource allocation, so a parent shortened by a fork can lose a success. -/
def mass (ws : List W) (weight : W → Nat) (event : W → Bool) : Nat :=
  (ws.map (fun w => if event w then weight w else 0)).sum

def extra (a b : W → Bool) (w : W) := a w && !(b w)

theorem balance (ws : List W) (weight : W → Nat) (a b : W → Bool) :
    mass ws weight a + mass ws weight (extra b a) =
    mass ws weight b + mass ws weight (extra a b) := by
  induction ws with
  | nil => rfl
  | cons w ws ih =>
    cases ha : a w <;> cases hb : b w <;>
      simp [mass,extra,ha,hb] at ih ⊢ <;> omega

theorem strict_gain_iff (ws : List W) (weight : W → Nat) (fork other : W → Bool) :
    mass ws weight other < mass ws weight fork ↔
    mass ws weight (extra other fork) < mass ws weight (extra fork other) := by
  have := balance ws weight fork other
  omega

/-- The shortened parent and its distinct sibling may have correlated
successes. All three masses refer to their actual fork allocations. -/
theorem union_overlap (ws : List W) (weight : W → Nat) (parent child : W → Bool) :
    mass ws weight (fun w => parent w || child w) + mass ws weight (fun w => parent w && child w)
      = mass ws weight parent + mass ws weight child := by
  induction ws with
  | nil => rfl
  | cons w ws ih =>
    cases hp : parent w <;> cases hc : child w <;>
      simp [mass,hp,hc] at ih ⊢ <;> omega

theorem overlap_threshold (ws : List W) (weight : W → Nat) (parent child : W → Bool) (best : Nat) :
    best < mass ws weight (fun w => parent w || child w) ↔
      best + mass ws weight (fun w => parent w && child w) <
        mass ws weight parent + mass ws weight child := by
  have := union_overlap ws weight parent child
  omega

structure Policy (W : Type) where
  quote : Quote
  success : W → Bool

/-- The alternatives include all strategies claimed by the comparison,
including continuing the parent or allocating the work to a later cut. -/
def strictlyWorth (ws : List W) (wgt : W → Nat) (b : Ledger)
    (fork : Policy W) (others : List (Policy W)) : Prop :=
  fits b fork.quote ∧ ∀ p ∈ others, fits b p.quote →
    mass ws wgt p.success < mass ws wgt fork.success

theorem worth_iff (ws : List W) (wgt : W → Nat) (b : Ledger)
    (fork : Policy W) (others : List (Policy W)) :
    strictlyWorth ws wgt b fork others ↔ fits b fork.quote ∧
      ∀ p ∈ others, fits b p.quote →
        mass ws wgt (extra p.success fork.success) < mass ws wgt (extra fork.success p.success) := by
  constructor
  · rintro ⟨ok, better⟩
    exact ⟨ok, fun p hp h => (strict_gain_iff ws wgt _ _).mp (better p hp h)⟩
  · rintro ⟨ok, margin⟩
    exact ⟨ok, fun p hp h => (strict_gain_iff ws wgt _ _).mpr (margin p hp h)⟩

/-- Bounds must refer to the same observed information, normalization,
horizon, feedback contract and action costs as the live decision. -/
theorem conservative_admission (ws : List W) (wgt : W → Nat) (b : Ledger)
    (fork : Policy W) (others : List (Policy W)) (ok : fits b fork.quote)
    (lo hi : Policy W → Nat)
    (cert : ∀ p ∈ others, fits b p.quote →
      lo p ≤ mass ws wgt (extra fork.success p.success) ∧
      mass ws wgt (extra p.success fork.success) ≤ hi p)
    (margin : ∀ p ∈ others, fits b p.quote → hi p < lo p) :
    strictlyWorth ws wgt b fork others := by
  apply (worth_iff ..).2
  refine ⟨ok,fun p hp fitsP => ?_⟩
  obtain ⟨h,k⟩ := cert p hp fitsP
  have := margin p hp fitsP
  omega

/-- Apply the gate prospectively, conditioned only on evidence available
at this cut. Certificate soundness below is an obligation of its producer. -/
def admits (bins : List Nat) (u v : Nat) (fresh distinct : Bool)
    (ws : List W) (wgt : W → Nat) (b : Ledger) (fork : Policy W)
    (others : List (Policy W)) (lo hi : Policy W → Nat) : Prop :=
  aboveEntropy bins u v = true ∧ fresh = true ∧ distinct = true ∧
  0 < (ws.map wgt).sum ∧ (∃ p ∈ others, fits b p.quote) ∧ fits b fork.quote ∧
  ∀ p ∈ others, fits b p.quote → hi p < lo p

theorem admitted_improves (bins : List Nat) (u v : Nat) (fresh distinct : Bool)
    (ws : List W) (wgt : W → Nat) (b : Ledger) (fork : Policy W)
    (others : List (Policy W)) (lo hi : Policy W → Nat)
    (grant : admits bins u v fresh distinct ws wgt b fork others lo hi)
    (soundBounds : ∀ p ∈ others, fits b p.quote →
      lo p ≤ mass ws wgt (extra fork.success p.success) ∧
      mass ws wgt (extra p.success fork.success) ≤ hi p) :
    strictlyWorth ws wgt b fork others ∧
      ∃ p ∈ others, fits b p.quote ∧ mass ws wgt p.success < mass ws wgt fork.success := by
  obtain ⟨_, _, _, _, ⟨p, hp, fitsP⟩, fitsFork, margin⟩ := grant
  have better := conservative_admission ws wgt b fork others fitsFork lo hi soundBounds margin
  exact ⟨better, p, hp, fitsP, better.2 p hp fitsP⟩

/-- Observable emission probabilities alone cannot identify the optimal
allocation. Two tasks share the entire token histogram, budget and parent.
Only the success correlation of the new sibling differs. -/
theorem identical_entropy_opposite_choice :
    let ws := [0,1,2,3,4,5,6,7]
    let wgt := fun (_ : Nat) => 1
    let keep := fun (w : Nat) => decide (w < 4)
    let short := fun (w : Nat) => decide (w < 2)
    let novel := fun (w : Nat) => decide (4 ≤ w ∧ w < 7)
    let similar := fun (w : Nat) => decide (w < 3)
    mass ws wgt novel = mass ws wgt similar ∧
    ¬ ∃ choose : List Nat → Bool,
      (choose [1,1] = true ↔ mass ws wgt keep < mass ws wgt (fun w => short w || novel w)) ∧
      (choose [1,1] = true ↔ mass ws wgt keep < mass ws wgt (fun w => short w || similar w)) := by
  dsimp only
  refine ⟨by decide, ?_⟩
  rintro ⟨_,good,bad⟩
  have loses := bad.mp (good.mpr (by decide))
  revert loses
  decide

/-- A log of the chosen outcome can have all three actions represented and
still have opposite optimal actions. Each row type chooses its own arm. -/
theorem selected_history_ambiguous :
    let ws := [0,1,2]
    let left := fun (row arm : Nat) => decide (arm = 0 ∨ arm = row)
    let right := fun (row arm : Nat) => decide (arm = 1 ∨ arm = row)
    ws.map (fun i => left i i) = ws.map (fun i => right i i) ∧
    mass ws (fun _ => 1) (left · 1) < mass ws (fun _ => 1) (left · 0) ∧
    mass ws (fun _ => 1) (right · 0) < mass ws (fun _ => 1) (right · 1) := by decide

theorem unpaired_overlap_unidentified :
    let ws := [false,true]
    let wt := fun (_ : Bool) => 1
    let a := fun w : Bool => w
    let b := fun w : Bool => !w
    mass ws wt a = mass ws wt b ∧
    mass ws wt (extra a a) = 0 ∧ mass ws wt (extra a b) = 1 ∧
    mass ws wt (extra b a) = 1 := by decide

inductive HistoryBand | high | low | wide deriving DecidableEq

/-- Read only after a fixed quota of 25 distinct terminal receipts. -/
def sealedBand (s f : Nat) : HistoryBand :=
  if f ≤ 1 then .high else if s ≤ 1 then .low else .wide

theorem streaming_band (s f newS newF : Nat) :
    sealedBand (min s 2 + newS) (min f 2 + newF) = sealedBand (s+newS) (f+newF) := by
  simp only [sealedBand]
  have hs : min s 2 + newS ≤ 1 ↔ s + newS ≤ 1 := by omega
  have hf : min f 2 + newF ≤ 1 ↔ f + newF ≤ 1 := by omega
  simp [hs,hf]

/-- The three-way partition is the coarsest lossless encoding for the
sealed arm-band query. Audit, new thresholds and other queries can require more. -/
theorem sealed_minimal (encode : Fin 26 → Z) :
    (∃ decode : Z → HistoryBand, ∀ s, decode (encode s) = sealedBand s.val (25-s.val)) ↔
    (∀ s t : Fin 26, encode s = encode t → sealedBand s.val (25-s.val) = sealedBand t.val (25-t.val)) := by
  constructor
  · rintro ⟨decode,h⟩ s t e
    rw [← h s, ← h t, e]
  · intro h
    classical
    refine ⟨fun z => if ex : ∃ s, encode s = z then
      sealedBand ex.choose.val (25-ex.choose.val) else .wide, ?_⟩
    intro s
    have ex : ∃ t, encode t = encode s := ⟨s,rfl⟩
    simp only [dite_eq_left ex]
    exact h _ _ ex.choose_spec

/-- With arbitrary out-of-order delivery and duplicate receipts, any
representation answering "may this slot settle?" recovers the pending
membership function on the issued domain. A watermark can encode it
when the transport provides a stronger ordering contract. -/
theorem pending_membership_necessary (encode : (I → Bool) → Z) (settle : Z → I → Bool)
    (exactQuery : ∀ pending i, settle (encode pending) i = pending i)
    (x y : I → Bool) : encode x = encode y ↔ x = y := by
  constructor
  · intro same
    funext i
    rw [← exactQuery x i, ← exactQuery y i, same]
  · exact congrArg encode

/-- Exact mass of at most one miss among n independent selected observations.
The next hit leaves the allowance unchanged. After a miss all other draws
must hit. The common denominator of this mass is d^n. -/
def nearHits (d p : Nat) : Nat → Nat
  | 0 => 1
  | n+1 => p * nearHits d p n + (d-p)*p^n

/-- Read one terminal result per assigned encounter. The argument of payoff
is the number of misses in this arm's stream of receipts. -/
def receiptMass (d p : Nat) : Nat → (Nat → Nat) → Nat
  | 0, payoff => payoff 0
  | n+1, payoff => p * receiptMass d p n payoff +
      (d-p) * receiptMass d p n (fun misses => payoff (misses+1))

theorem no_mass (d p n : Nat) : receiptMass d p n (fun _ => 0) = 0 := by
  induction n <;> simp_all [receiptMass]

theorem all_hits (d p n : Nat) :
    receiptMass d p n (fun m => if m=0 then 1 else 0) = p^n := by
  induction n with
  | zero => simp [receiptMass]
  | succ n ih => simp [receiptMass,ih,no_mass,Nat.pow_succ,Nat.mul_comm]

theorem selected_tail_exact (d p n : Nat) :
    receiptMass d p n (fun m => if m≤1 then 1 else 0) = nearHits d p n := by
  induction n with
  | zero => simp [receiptMass,nearHits]
  | succ n ih => simp [receiptMass,nearHits,ih,all_hits]

theorem all_le_near (d p n : Nat) : p^n ≤ nearHits d p n := by
  induction n with
  | zero => simp [nearHits]
  | succ n ih =>
    simp only [Nat.pow_succ, nearHits]
    have := Nat.mul_le_mul_left p ih
    rw [Nat.mul_comm (p^n) p]
    omega

theorem near_mono (d p q n : Nat) (h : p ≤ q) (hq : q ≤ d) :
    nearHits d p n ≤ nearHits d q n := by
  induction n with
  | zero => simp [nearHits]
  | succ n ih =>
    simp only [nearHits]
    have up := Nat.add_le_add (Nat.mul_le_mul_left p ih)
      (Nat.mul_le_mul_left (d-p) (Nat.pow_le_pow_left h n))
    apply Nat.le_trans up
    have splitD : d-p = (d-q)+(q-p) := by omega
    have splitQ : p+(q-p) = q := by omega
    have shift := Nat.mul_le_mul_left (q-p) (all_le_near d q n)
    have cost := congrArg (fun x => x*q^n) splitD
    have gain := congrArg (fun x => x*nearHits d q n) splitQ
    simp only [Nat.add_mul] at cost gain
    omega

theorem near_scale (d p m n : Nat) :
    nearHits (d*m) (p*m) n = m^n * nearHits d p n := by
  induction n with
  | zero => simp [nearHits]
  | succ n ih =>
    simp only [nearHits, ih, ← Nat.sub_mul, Nat.mul_pow, Nat.pow_succ, Nat.mul_add]
    ac_rfl

/-- A rational success rate can always be written p/(4*m) after scaling.
This bounds false high declarations under p/(4*m) ≤ 3/4. Substituting the
failure numerator bounds false low declarations under success rate ≥ 1/4. -/
theorem one_tail_risk (m p : Nat) (null : p ≤ 3*m) :
    120 * nearHits (4*m) p 25 ≤ (4*m)^25 := by
  have bound := near_mono (4*m) p (3*m) 25 null (by omega)
  rw [near_scale] at bound
  have exactRisk : 120 * nearHits 4 3 25 ≤ 4^25 := by decide
  calc
    _ ≤ 120 * (m^25 * nearHits 4 3 25) := Nat.mul_le_mul_left _ bound
    _ = m^25 * (120 * nearHits 4 3 25) := by ac_rfl
    _ ≤ m^25 * 4^25 := Nat.mul_le_mul_left _ exactRisk
    _ = _ := by rw [Nat.mul_pow, Nat.mul_comm]

theorem union_le (ws : List W) (weight : W → Nat) (a b : W → Bool) :
    mass ws weight (fun w => a w || b w) ≤ mass ws weight a + mass ws weight b := by
  induction ws with
  | nil => simp [mass]
  | cons w ws ih =>
    cases ha : a w <;> cases hb : b w <;> simp [mass,ha,hb] at ih ⊢ <;> omega

/-- A simultaneous guarantee permits choosing any feasible arm *after* seeing
the history. Taking a union does not assume independent counterfactual outcomes. -/
theorem family_risk (ws : List W) (weight : W → Nat) (total : Nat) (events : List (W → Bool))
    (tails : ∀ e ∈ events, 120 * mass ws weight e ≤ total) :
    120 * mass ws weight (fun w => events.any (fun e => e w)) ≤ events.length * total := by
  induction events with
  | nil =>
    simp [mass]
    induction ws <;> simp_all
  | cons e es ih =>
    have h := tails e (by simp)
    have k := ih (fun f hf => tails f (by simp [hf]))
    have u := union_le ws weight e (fun w => es.any (fun f => f w))
    simp only [List.any_cons, List.length_cons, Nat.succ_mul]
    omega

theorem simultaneous_95 (ws : List W) (weight : W → Nat) (events : List (W → Bool))
    (six : events.length ≤ 6) (total : Nat)
    (tails : ∀ e ∈ events, 120 * mass ws weight e ≤ total) :
    20 * mass ws weight (fun w => events.any (fun e => e w)) ≤ total := by
  have h := family_risk ws weight total events tails
  have k := Nat.mul_le_mul_right total six
  omega

/-- Supply two views of each arm's *same* 25 receipts: success as a hit
(count failures), and failure as a hit (count successes). The numerator in
the latter view is the complement of that in the first. -/
structure AssignedSide (W : Type) where
  hitWeight : Nat
  misses : W → Nat

def falseBound (scale : Nat) (side : AssignedSide W) (w : W) : Bool :=
  decide (side.hitWeight < 3*scale ∧ side.misses w ≤ 1)

/-- End-to-end error control. The assumption is the per-arm sampling law
for factual counts under exogenous assignment and fixed quotas. It gives
no bounds on success and supplies no observations of unchosen policies. -/
theorem chosen_history_coverage (ws : List W) (weight : W → Nat)
    (sides : List (AssignedSide W)) (six : sides.length ≤ 6) (scale : Nat) (pos : 0 < scale)
    (sample : ∀ s ∈ sides, ∀ e : Nat → Bool,
      mass ws weight (fun w => e (s.misses w)) * (4*scale)^25 =
      (ws.map weight).sum * receiptMass (4*scale) s.hitWeight 25 (fun n => if e n then 1 else 0)) :
    20 * mass ws weight (fun w => sides.any (fun s => falseBound scale s w)) ≤ (ws.map weight).sum := by
  have tails : ∀ e ∈ sides.map (falseBound scale), 120 * mass ws weight e ≤ (ws.map weight).sum := by
    intro e he
    obtain ⟨s,hs,rfl⟩ := List.mem_map.mp he
    by_cases h : s.hitWeight < 3*scale
    · have eqn := sample s hs (fun n => decide (n≤1))
      simp only [decide_eq_true_eq, selected_tail_exact] at eqn
      have bound := one_tail_risk scale s.hitWeight (Nat.le_of_lt h)
      have eventEq : falseBound scale s = fun w => decide (s.misses w ≤ 1) := by
        funext w
        simp [falseBound,h]
      rw [eventEq]
      apply Nat.le_of_mul_le_mul_left (c := (4*scale)^25) _ (Nat.pow_pos (by omega))
      calc
        _ = 120 * (mass ws weight (fun w => decide (s.misses w ≤ 1)) * (4*scale)^25) := by ac_rfl
        _ = _ := congrArg (120 * ·) eqn
        _ = (ws.map weight).sum * (120 * nearHits (4*scale) s.hitWeight 25) := by ac_rfl
        _ ≤ _ := by simpa [Nat.mul_comm] using Nat.mul_le_mul_left (ws.map weight).sum bound
    · have zero : ∀ xs : List W, mass xs weight (falseBound scale s) = 0 := by
        intro xs
        induction xs with
        | nil => rfl
        | cons w xs ih => simpa [mass,falseBound,h] using ih
      simp [zero]
  simpa [Function.comp_def] using simultaneous_95 ws weight (sides.map (falseBound scale)) (by simpa using six) _ tails

/-- Unpaired samples only bound the discordant events. These bounds use the
same coupling of futures as strict_gain_iff and make no independence assumption. -/
theorem chosen_discordance (ws : List W) (weight : W → Nat) (a b : W → Bool)
    (lo hi : Nat) (ha : lo ≤ mass ws weight a) (hb : mass ws weight b ≤ hi) :
    lo-hi ≤ mass ws weight (extra a b) ∧
    mass ws weight (extra b a) ≤ min hi ((ws.map weight).sum-lo) := by
  have aux : mass ws weight (extra b a) ≤ mass ws weight b ∧
      mass ws weight a + mass ws weight (extra b a) ≤ (ws.map weight).sum := by
    clear ha hb
    induction ws with
    | nil => simp [mass]
    | cons w ws ih =>
      cases x : a w <;> cases y : b w <;> simp [mass,extra,x,y] at ih ⊢ <;> omega
  have h := balance ws weight a b
  omega

theorem high_beats_low (ws : List W) (weight : W → Nat) (a b : W → Bool)
    (quarter : Nat) (pos : 0 < quarter)
    (high : 3*quarter ≤ mass ws weight a) (low : mass ws weight b ≤ quarter) :
    2*quarter ≤ mass ws weight (extra a b) ∧
    mass ws weight (extra b a) ≤ quarter ∧ mass ws weight b < mass ws weight a := by
  have := chosen_discordance ws weight a b (3*quarter) quarter high low
  omega

/-- Non-overlapping charges on one campaign ledger. The quotes are for the
same priced policies used in the study, including their horizon/verifier. -/
def historyCharge (quota fork keep later collect maintain : Nat) :=
  quota * (fork + keep + later + 3*(collect + maintain))

theorem budget_after_history (b : Ledger) (quota fork keep later collect maintain query : Nat)
    (next : Quote) :
    fits {b with charged := b.charged + historyCharge quota fork keep later collect maintain + query} next ↔
    b.charged + quota*(fork+keep+later+3*(collect+maintain)) + query + b.reserved + next.work ≤ b.cap ∧
      b.heldPages + next.extraPages ≤ b.pageCap := by rfl

/-- Before collection the objective is total verified successes on the same
arrivals. These four nonnegative quantities are on a common probability
scale. When every encounter fits, the second phase has constant marginal
value averaged over the *whole* sealed-panel distribution. -/
theorem strict_reuse_cutoff (studyInit blindInit studyRate blindRate n : Nat)
    (cost : studyInit ≤ blindInit) (gain : blindRate < studyRate) :
    blindInit + n*blindRate < studyInit + n*studyRate ↔
      (blindInit-studyInit)/(studyRate-blindRate) < n := by
  rw [Nat.div_lt_iff_lt_mul (Nat.sub_pos_of_lt gain), Nat.mul_sub]
  omega

theorem no_reuse_gain (studyInit blindInit studyRate blindRate n : Nat)
    (cost : studyInit ≤ blindInit) (gain : studyRate ≤ blindRate) :
    studyInit+n*studyRate ≤ blindInit+n*blindRate :=
  Nat.add_le_add cost (Nat.mul_le_mul_left n gain)

/-- These are the two observable deployment routes in the rare-specialist
witness: a qualifying fork panel, or keep by grant/fallback. A lookup can
still be made on a non-decisive panel. At the last four work units only
defer fits. The caller has already set aside the two protected units. -/
structure Visits where
  forks : Nat := 0
  keeps : Nat := 0
  defers : Nat := 0
  reads : Nat := 0
  deriving DecidableEq

def Visits.work (v : Visits) := 8*v.forks + 5*v.keeps + 4*v.defers + v.reads
def Visits.add (a b : Visits) : Visits :=
  ⟨a.forks+b.forks, a.keeps+b.keeps, a.defers+b.defers, a.reads+b.reads⟩

def visit (grant : Bool) (cash : Nat) : Visits :=
  if grant && decide (9 ≤ cash) then {forks := 1, reads := 1}
  else if 6 ≤ cash then {keeps := 1, reads := 1}
  else if 5 ≤ cash then {keeps := 1}
  else if 4 ≤ cash then {defers := 1} else {}

def deploy (grant : Bool) : Nat → Nat → Visits
  | 0, _ => {}
  | n+1, cash =>
    if cash < 4 then {} else
    let one := visit grant cash
    one.add (deploy grant n (cash-one.work))

theorem deployment_within_cap (grant : Bool) (n cash : Nat) :
    (deploy grant n cash).work ≤ cash := by
  induction n generalizing cash with
  | zero => simp [deploy,Visits.work]
  | succ n ih =>
    let one := visit grant cash
    have single : one.work ≤ cash := by
      dsimp [one,visit]
      repeat' split
      all_goals simp_all [Visits.work]
    have rest := ih (cash-one.work)
    have addCost (x y : Visits) : (x.add y).work = x.work+y.work := by
      simp [Visits.add,Visits.work,Nat.mul_add]
      omega
    simp only [deploy]
    split
    · simp [Visits.work]
    · change (one.add (deploy grant n (cash-one.work))).work ≤ cash
      rw [addCost]
      omega

theorem fully_funded_visits (grant : Bool) (n cash : Nat) (funded : 9*n ≤ cash) :
    deploy grant n cash =
      (if grant then {forks := n, reads := n} else {keeps := n, reads := n}) := by
  induction n generalizing cash with
  | zero => cases grant <;> rfl
  | succ n ih =>
    have enough : 9 ≤ cash := by omega
    have six : 6 ≤ cash := by omega
    have live : ¬cash < 4 := by omega
    have fk := ih (cash-9) (by omega)
    have kp := ih (cash-6) (by omega)
    cases grant <;> simp_all [deploy,visit,Visits.add,Visits.work,Nat.add_comm]

/-- One latent cohort type persists through all requests. With prior mass
good/total a fork always succeeds; otherwise it always fails. Keep succeeds
independently with probability 1/20 in either type, and defer never succeeds.
An independently assigned 25-keep panel qualifies a fork on at most one keep
success. The very same panel is reused on all matching future arrivals. -/
def panelDen := 20^25
def keepLowWeight := nearHits 20 19 25
def campaignStudy (good total cap n : Nat) : Nat :=
  let yes := good*keepLowWeight
  let paths := total*panelDen
  let on := deploy true n (cap-577)
  let off := deploy false n (cap-577)
  25*(20*good+total)*panelDen + yes*(20*on.forks+on.keeps) + (paths-yes)*off.keeps

def campaignKeep (total cap n : Nat) : Nat :=
  min (75+n) ((cap-2)/5) * (total*panelDen)

/-- The no-study actions have identical observation laws in both latent
types. For any choice of keep/defer counts (even after seeing their
receipts), the maximal number of funded keep visits is attained greedily.
The same counting argument favors always deferring when it is at least
as successful as keep and costs less. -/
theorem direct_keep_capacity (n cash k d : Nat) (arrivals : k+d ≤ n)
    (funded : 5*k+4*d ≤ cash) : k ≤ min n (cash/5) := by omega

/-- For any fixed keep count, fill the remaining feasible slots with
defer. Enumerating these attainable points covers every direct mixture
for arbitrary nonnegative arm rewards. -/
theorem direct_frontier (n cash k d keepRate deferRate : Nat)
    (arrivals : k+d ≤ n) (funded : 5*k+4*d ≤ cash) :
    let room := min (n-k) ((cash-5*k)/4)
    k+room ≤ n ∧ 5*k+4*room ≤ cash ∧ k*keepRate+d*deferRate ≤ k*keepRate+room*deferRate := by
  dsimp only
  have bound : d ≤ min (n-k) ((cash-5*k)/4) := by omega
  exact ⟨by omega, by omega, Nat.add_le_add_left (Nat.mul_le_mul_right deferRate bound) _⟩

theorem direct_defer_capacity (n cash k d keepRate deferRate : Nat)
    (arrivals : k+d ≤ n) (funded : 5*k+4*d ≤ cash) (better : keepRate ≤ deferRate) :
    k*keepRate+d*deferRate ≤ min n (cash/4)*deferRate := by
  have count : k+d ≤ min n (cash/4) := by omega
  calc
    _ ≤ k*deferRate+d*deferRate := Nat.add_le_add_right (Nat.mul_le_mul_left _ better) _
    _ = _ := (Nat.add_mul _ _ _).symm
    _ ≤ _ := Nat.mul_le_mul_right _ count

theorem campaign_funded_value (good total cap n : Nat) (prior : good ≤ total)
    (funded : 577+9*n ≤ cap) :
    campaignStudy good total cap n =
      25*(20*good+total)*panelDen + (total*panelDen + 19*(good*keepLowWeight))*n ∧
    campaignKeep total cap n = (75+n)*(total*panelDen) := by
  have h : 9*n ≤ cap-577 := by omega
  have fit : 75+n ≤ (cap-2)/5 := by omega
  have bounded : good*keepLowWeight ≤ total*panelDen :=
    Nat.mul_le_mul prior (by decide)
  refine ⟨?_, by simp [campaignKeep, fit]⟩
  simp [campaignStudy,fully_funded_visits true n _ h,fully_funded_visits false n _ h]
  rw [Nat.sub_mul, Nat.add_mul, Nat.mul_assoc 19]
  have order := Nat.mul_le_mul_right n bounded
  have assoc : good*keepLowWeight*(20*n) = 20*(good*keepLowWeight*n) := by ac_rfl
  omega


end Kontinuum.EntropyBranchGovernor
