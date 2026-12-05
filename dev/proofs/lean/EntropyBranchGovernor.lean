-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import Lean.Data.Json

namespace Kontinuum.EntropyBranchGovernor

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

private theorem no_mass (d p n : Nat) : receiptMass d p n (fun _ => 0) = 0 := by
  induction n <;> simp_all [receiptMass]

private theorem all_hits (d p n : Nat) :
    receiptMass d p n (fun m => if m=0 then 1 else 0) = p^n := by
  induction n with
  | zero => simp [receiptMass]
  | succ n ih => simp [receiptMass,ih,no_mass,Nat.pow_succ,Nat.mul_comm]

theorem selected_tail_exact (d p n : Nat) :
    receiptMass d p n (fun m => if m≤1 then 1 else 0) = nearHits d p n := by
  induction n with
  | zero => simp [receiptMass,nearHits]
  | succ n ih => simp [receiptMass,nearHits,ih,all_hits]

private theorem all_le_near (d p n : Nat) : p^n ≤ nearHits d p n := by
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

private theorem near_scale (d p m n : Nat) :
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

private theorem union_le (ws : List W) (weight : W → Nat) (a b : W → Bool) :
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

/-- No receipts in either case. The second prior puts zero mass on a useful
fork; more reuse can never recoup the exploratory loss in that cohort. -/
theorem no_unconditional_purchase :
    campaignKeep 20 950 41 < campaignStudy 1 20 950 41 ∧
    campaignStudy 0 20 950 41 < campaignKeep 20 950 41 := by decide

theorem first_paid_reuse (n cap : Nat) (funded : 577+9*n ≤ cap) :
    campaignKeep 20 cap n < campaignStudy 1 20 cap n ↔ 41 ≤ n := by
  obtain ⟨sv,bv⟩ := campaign_funded_value 1 20 cap n (by decide) funded
  rw [sv,bv,Nat.add_mul]
  have cut := strict_reuse_cutoff (25*(20*1+20)*panelDen) (75*(20*panelDen))
    (20*panelDen+19*(1*keepLowWeight)) (20*panelDen) n (by decide) (by decide)
  rw [Nat.mul_comm (20*panelDen+19*(1*keepLowWeight)) n]
  rw [cut]
  change 40 < n ↔ _
  omega

theorem constrained_reversal :
    campaignStudy 1 20 950 40 < campaignKeep 20 950 40 ∧
    campaignKeep 20 950 41 < campaignStudy 1 20 950 41 ∧
    campaignStudy 1 20 950 42 < campaignKeep 20 950 42 ∧
    campaignStudy 1 20 950 114 < campaignKeep 20 950 114 ∧
    campaignStudy 1 20 945 41 < campaignKeep 20 945 41 := by decide

/-- When the budget can fund each possible route, the least favorable
specialist prior controls a robust decision over the entire interval.
The interval must be justified before this study. -/
theorem prior_floor (lo hi total cap n : Nat) (ordered : lo ≤ hi) (valid : hi ≤ total)
    (funded : 577+9*n ≤ cap) :
    (∀ p, lo ≤ p → p ≤ hi → campaignKeep total cap n < campaignStudy p total cap n) ↔
      campaignKeep total cap n < campaignStudy lo total cap n := by
  constructor
  · exact fun all => all lo (Nat.le_refl _) ordered
  · intro good p lower upper
    have low := (campaign_funded_value lo total cap n (Nat.le_trans ordered valid) funded).1
    have actual := (campaign_funded_value p total cap n (Nat.le_trans upper valid) funded).1
    rw [low] at good
    rw [actual]
    apply Nat.lt_of_lt_of_le good
    exact Nat.add_le_add
      (Nat.mul_le_mul_right _ (Nat.mul_le_mul_left _ (Nat.add_le_add_right (Nat.mul_le_mul_left _ lower) _)))
      (Nat.mul_le_mul_right _ (Nat.add_le_add_left (Nat.mul_le_mul_left _ (Nat.mul_le_mul_right _ lower)) _))

theorem reuse_sensitivity :
    campaignStudy 4 100 1135 61 ≤ campaignKeep 100 1135 61 ∧
    campaignKeep 100 1135 62 < campaignStudy 4 100 1135 62 ∧
    campaignStudy 6 100 829 27 ≤ campaignKeep 100 829 27 ∧
    campaignKeep 100 829 28 < campaignStudy 6 100 829 28 := by decide

/-- Independent historical units are entire cohorts. Conditional on a
fixed population rate p/d, multiply capital by u or v for the one factual
bit from each cohort. No independence is required between bits *within*
a cohort (fork diagnosis, window length, or their conjunction). -/
def historyLaw (d p u v : Nat) : Nat → Nat → (Nat → Nat) → Nat
  | 0, c, f => f c
  | n+1, c, f => p*historyLaw d p u v n (c*u) f + (d-p)*historyLaw d p u v n (c*v) f

private theorem capital_bound (d p u v threshold n c : Nat) :
    threshold*historyLaw d p u v n c (fun x => if threshold ≤ x then 1 else 0) ≤
      c*(p*u+(d-p)*v)^n := by
  induction n generalizing c with
  | zero => simp only [historyLaw,Nat.pow_zero,Nat.mul_one]; split <;> simp_all
  | succ n ih =>
    simp only [historyLaw,Nat.pow_succ]
    rw [Nat.mul_add threshold]
    have hit := Nat.mul_le_mul_left p (ih (c*u))
    have miss := Nat.mul_le_mul_left (d-p) (ih (c*v))
    calc
      _ = _ := by
        rw [Nat.mul_left_comm threshold p, Nat.mul_left_comm threshold (d-p)]
      _ ≤ _ := Nat.add_le_add hit miss
      _ = c*((p*u+(d-p)*v)^n*(p*u+(d-p)*v)) := by
        rw [Nat.mul_add, Nat.mul_add]; ac_rfl

/-- A predeclared side can falsely issue on at most 1/120 of fixed-look
IID calibration batches under its null. Denominators need no rate grid. -/
theorem external_tail_risk (d p u v unit n : Nat) (positive : 0 < unit)
    (fair : p*u+(d-p)*v ≤ d*unit) :
    120*historyLaw d p u v n 1 (fun c => if 120*unit^n ≤ c then 1 else 0) ≤ d^n := by
  apply Nat.le_of_mul_le_mul_left (c := unit^n) _ (Nat.pow_pos positive)
  have h := capital_bound d p u v (120*unit^n) n 1
  have k := Nat.pow_le_pow_left fair n
  rw [Nat.one_mul] at h
  rw [Nat.mul_pow] at k
  calc
    _ = (120*unit^n)*_ := by ac_rfl
    _ ≤ _ := h
    _ ≤ _ := by simpa [Nat.mul_comm] using k

theorem forecast_test_nulls (d joint bad long : Nat) (j : joint ≤ d) (b : bad ≤ d) :
    (20*joint ≤ d → joint*30+(d-joint)*10 ≤ d*11) ∧
    (10*bad ≤ 7*d → bad*20+(d-bad)*10 ≤ d*17) ∧
    (20*long ≤ 19*d → long*20+(d-long)*0 ≤ d*19) := by omega

/-- Fixed-look risk across the three tests, even using the same joined rows. -/
theorem external_family_coverage (ws : List W) (weight : W → Nat) (es : List (W → Bool))
    (three : es.length = 3) (total : Nat)
    (iidSides : ∀ e ∈ es, 120*mass ws weight e ≤ total) :
    40*mass ws weight (fun w => es.any (fun e => e w)) ≤ total := by
  have h := family_risk ws weight total es iidSides
  rw [three] at h
  omega

def crosses (hits n u v unit : Nat) : Bool :=
  decide (120*unit^n ≤ u^hits*v^(n-hits))

def observedCapital (u v : Nat) : List Bool → Nat
  | [] => 1
  | b :: bs => (if b then u else v) * observedCapital u v bs

theorem archive_capital_counts (u v : Nat) (bs : List Bool) :
    observedCapital u v bs = u^(bs.count true)*v^(bs.count false) ∧
    bs.count true + bs.count false = bs.length := by
  induction bs with
  | nil => simp [observedCapital]
  | cons b bs ih =>
    cases b <;> simp [observedCapital,ih.1,Nat.pow_succ,
      Nat.mul_assoc,Nat.mul_comm,Nat.mul_left_comm] <;> omega

/-- The sampling input describes the distribution of a factual projection
of the external rows for every payoff. The risk bound is a consequence.
All three projections may use the very same window IDs. -/
theorem factual_forecast_side (ws : List W) (weight : W → Nat) (rows : W → List Bool)
    (d p u v unit n : Nat) (denPos : 0 < d) (unitPos : 0 < unit)
    (fair : p*u+(d-p)*v ≤ d*unit)
    (sample : ∀ f : Nat → Nat,
      (ws.map (fun w => weight w * f (observedCapital u v (rows w)))).sum * d^n =
      (ws.map weight).sum * historyLaw d p u v n 1 f) :
    120 * mass ws weight (fun w => decide (120*unit^n ≤ observedCapital u v (rows w))) ≤
      (ws.map weight).sum := by
  let event (w : W) := decide (120*unit^n ≤ observedCapital u v (rows w))
  have eqn := sample (fun c => if 120*unit^n ≤ c then 1 else 0)
  have eqMass : mass ws weight event =
      (ws.map (fun w => weight w * (if 120*unit^n ≤ observedCapital u v (rows w) then 1 else 0))).sum := by
    unfold mass event
    congr 1
    apply List.map_congr_left
    intro w _
    by_cases h : 120*unit^n ≤ observedCapital u v (rows w) <;> simp [h]
  change 120*mass ws weight event ≤ _
  apply Nat.le_of_mul_le_mul_left (c := d^n) _ (Nat.pow_pos denPos)
  calc
    _ = 120*(mass ws weight event * d^n) := by ac_rfl
    _ = _ := congrArg (120 * ·) (eqMass ▸ eqn)
    _ = (ws.map weight).sum * (120 * historyLaw d p u v n 1 _) := by ac_rfl
    _ ≤ _ := by simpa [Nat.mul_comm] using
      Nat.mul_le_mul_left (ws.map weight).sum (external_tail_risk d p u v unit n unitPos fair)

theorem external_history_witness :
    crosses 16 100 30 10 11 ∧ crosses 84 100 20 10 17 ∧ crosses 100 100 20 0 19 ∧
    crosses 5 100 30 10 11 = false ∧ crosses 99 100 20 0 19 = false := by decide

/-- Counts of the four possible joined labels are reconstructible from
the cohort denominator and the three projections. -/
structure WindowCells where
  goodLong : Nat
  goodShort : Nat
  badLong : Nat
  badShort : Nat
  deriving DecidableEq

def WindowCells.good (c : WindowCells) := c.goodLong+c.goodShort
def WindowCells.long (c : WindowCells) := c.goodLong+c.badLong
def WindowCells.total (c : WindowCells) := c.good+c.badLong+c.badShort

theorem joined_counts_exact (a b : WindowCells) :
    (a.total = b.total ∧ a.good = b.good ∧ a.long = b.long ∧ a.goodLong = b.goodLong) ↔ a = b := by
  cases a; cases b
  simp [WindowCells.total,WindowCells.good,WindowCells.long,WindowCells.mk.injEq]
  omega

/-- Fully funded 75+41 matched arrivals. A short window gives no reuse;
expired arrivals still get keep. For intermediate lengths, replacing them
by zero gives a lower bound in this rare-fork law. Scale = 20*total*panelDen. -/
def windowStudy (c : WindowCells) :=
  (25*(20*c.good+c.total) + 41*c.total)*panelDen + 41*19*c.goodLong*keepLowWeight
def windowKeep (c : WindowCells) := 116*c.total*panelDen

theorem paired_window_margin (c : WindowCells) :
    windowKeep c < windowStudy c ↔
      50*c.total*panelDen < 500*c.good*panelDen + 41*19*c.goodLong*keepLowWeight := by
  simp only [windowStudy,windowKeep,Nat.mul_add,Nat.add_mul,Nat.mul_assoc]
  omega

theorem qualified_window_purchase (c : WindowCells) (nonempty : 0 < c.total)
    (jointFloor : c.total ≤ 20*c.goodLong) : windowKeep c < windowStudy c := by
  apply (paired_window_margin c).mpr
  have k : 50*20*panelDen < 500*panelDen+41*19*keepLowWeight := by decide
  have nz : 0 < c.goodLong := by omega
  have h := Nat.mul_lt_mul_of_pos_right k nz
  have le := Nat.mul_le_mul_right (50*panelDen) jointFloor
  have a := Nat.mul_le_mul_right (500*panelDen) (show c.goodLong ≤ c.good by unfold WindowCells.good; omega)
  calc
    _ = c.total*(50*panelDen) := by ac_rfl
    _ ≤ (20*c.goodLong)*(50*panelDen) := le
    _ = (50*20*panelDen)*c.goodLong := by ac_rfl
    _ < _ := h
    _ = c.goodLong*(500*panelDen)+41*19*c.goodLong*keepLowWeight := by rw [Nat.add_mul]; ac_rfl
    _ ≤ c.good*(500*panelDen)+41*19*c.goodLong*keepLowWeight := Nat.add_le_add_right a _
    _ = _ := by ac_rfl

theorem before_expiry_floor (c : WindowCells) (opportunities : Nat)
    (longRows : 41*c.goodLong ≤ opportunities) :
    windowStudy c ≤ (25*(20*c.good+c.total)+41*c.total)*panelDen + 19*opportunities*keepLowWeight := by
  unfold windowStudy
  apply Nat.add_le_add_left
  have h := Nat.mul_le_mul_right keepLowWeight (Nat.mul_le_mul_left 19 longRows)
  simpa [Nat.mul_assoc,Nat.mul_left_comm,Nat.mul_comm] using h

theorem marginals_hide_purchase :
    let a : WindowCells := ⟨1,0,18,1⟩
    let b : WindowCells := ⟨0,1,19,0⟩
    a.good = b.good ∧ a.long = b.long ∧ a.total = b.total ∧
    windowKeep a < windowStudy a ∧ windowStudy b < windowKeep b := by decide

/-- Even correct fixed-look coverage permits a purchase at a losing true
rate. In the IID all-long population with one useful type in 25, an ordered
16-hit/84-miss archive has positive mass and issues the three bounds. Direct
receives the same full service on every refusal. Averaging the gate before
reading the archive strictly loses for any positive mass of purchases. -/
theorem forecast_can_lose_before_read (issued total : Nat)
    (someIssued : 0 < issued) (valid : issued ≤ total) :
    let c : WindowCells := ⟨1,0,24,0⟩
    0 < 1^16*24^84 ∧ crosses 16 100 30 10 11 ∧ crosses 84 100 20 10 17 ∧
      crosses 100 100 20 0 19 ∧
      issued*windowStudy c+(total-issued)*windowKeep c < total*windowKeep c := by
  dsimp only
  refine ⟨by decide, by decide, by decide, by decide, ?_⟩
  have h : windowStudy ⟨1,0,24,0⟩ < windowKeep ⟨1,0,24,0⟩ := by decide
  have ht : issued+(total-issued) = total := by omega
  calc
    _ < _ := Nat.add_lt_add_right (Nat.mul_lt_mul_of_pos_left h someIssued) _
    _ = _ := by rw [← Nat.add_mul, ht]

/-- A factual first receipt partitions the possible worlds. Optimize the
next action within each observed class, sharing the same choice for every
world in that class. All terms include the cost-constrained horizon. -/
theorem value_of_direct_receipt (keepHit deferHit keepMiss deferMiss : Nat) :
    max (keepHit+keepMiss) (deferHit+deferMiss) ≤ max keepHit deferHit + max keepMiss deferMiss := by omega

theorem direct_receipt_reverses :
    let future := 41
    -- Two equally weighted types, keep/defer have opposite deterministic
    -- outcomes. Either first receipt identifies the type. Fork succeeds in both.
    let fixedDirect := 75+future
    let paidCeiling := 2*(50+future)
    let adaptiveDirect := 1+2*(74+future)
    fixedDirect < 100+future ∧ paidCeiling < adaptiveDirect ∧
      2+1+5*(75+future) ≤ 950 := by decide

/-- A direct receipt whose independently validated tag authorizes forks can
finance 25 useful forks and 49 keeps after its first keep. The fully funded
panel makes 25 forks, 25 keeps and 25 defers. In the remaining window the
tagged policy takes every useful fork, even if the panel would miss it. -/
theorem authorized_direct_dominates :
    (1+49+25*20 > 25+25*20) ∧ (75 > 25) ∧
    5+1+25*9+49*5+41*9+2 ≤ 950 := by decide

theorem authorized_single_probe_dominates :
    25*20+50 > 25*20+25 ∧ 74 > 25 ∧
    8+1+24*9+50*5+41*9+2 ≤ 950 := by decide

theorem forecast_path_budget (fee cap : Nat) :
    (fee+2+5*116 ≤ cap ∧ fee+575+2+9*41 ≤ cap) ↔ fee+946 ≤ cap := by omega

/-- For a persistent two-type cohort, each action has its own qualified
conditional *factual* success law. The receipt here is that success bit. -/
inductive NoisyArm where | keep | later | fork deriving DecidableEq, Repr
structure TypeMass where
  good : Nat
  other : Nat
  deriving DecidableEq, Repr

def TypeMass.times (a b : TypeMass) : TypeMass := ⟨a.good*b.good,a.other*b.other⟩
def TypeMass.total (a : TypeMass) := a.good+a.other
def noisyPrice : NoisyArm → Nat | .keep => 5 | .later => 4 | .fork => 8
abbrev Channel := NoisyArm → TypeMass
abbrev ArmBit := NoisyArm × Bool
def likelihood (d : Nat) (ch : Channel) (r : ArmBit) : TypeMass :=
  let m := ch r.1
  if r.2 then m else ⟨d-m.good,d-m.other⟩

def posteriorMass (d : Nat) (ch : Channel) (prior : TypeMass) (history : List ArmBit) :=
  history.foldl (fun m r => m.times (likelihood d ch r)) prior

theorem chosen_factorization (d : Nat) (ch : Channel) (m : TypeMass) (xs : List ArmBit) :
    posteriorMass d ch m xs =
      ⟨m.good*(xs.map (fun r => (likelihood d ch r).good)).prod,
       m.other*(xs.map (fun r => (likelihood d ch r).other)).prod⟩ := by
  induction xs generalizing m with
  | nil => simp [posteriorMass]
  | cons a xs ih =>
    change posteriorMass d ch (m.times (likelihood d ch a)) xs = _
    rw [ih]
    simp [TypeMass.times,Nat.mul_assoc]

theorem chosen_order_irrelevant (d : Nat) (ch : Channel) (m : TypeMass)
    (xs ys : List ArmBit) (same : xs.Perm ys) :
    posteriorMass d ch m xs = posteriorMass d ch m ys := by
  simp only [chosen_factorization]
  rw [(same.map (fun r => (likelihood d ch r).good)).prod_nat,
      (same.map (fun r => (likelihood d ch r).other)).prod_nat]

/-- Any exact encoding answering the type-probability query distinguishes
different posterior odds. Counts or row IDs need not be reconstructed by
this statistical query; retry handling separately needs their membership. -/
theorem noisy_query_minimum (encode : TypeMass → S) (num den : S → Nat)
    (positive : ∀ m, 0 < den (encode m))
    (correct : ∀ m, num (encode m)*m.total = m.good*den (encode m))
    (a b : TypeMass) (same : encode a = encode b) :
    a.good*b.total = b.good*a.total := by
  have ha := correct a
  rw [same] at ha
  have hb := correct b
  apply Nat.eq_of_mul_eq_mul_right (positive b)
  calc
    _ = (a.good*den (encode b))*b.total := by ac_rfl
    _ = (num (encode b)*a.total)*b.total := by rw [ha]
    _ = (num (encode b)*b.total)*a.total := by ac_rfl
    _ = (b.good*den (encode b))*a.total := by rw [hb]
    _ = _ := by ac_rfl

structure NoisyLaw where
  den : Nat
  ch : Channel
  reward : Channel
  fee : Nat
  forkOK : TypeMass → Bool

abbrev NoisyChoice := NoisyArm × Bool
def noisyChoices : List NoisyChoice :=
  [(.keep,false),(.later,false),(.fork,false),(.keep,true),(.later,true),(.fork,true)]

/-- Successes on one common scale (g+b)*den^remaining. Bypassing the query
cannot select different next policies for the two hidden outcomes. -/
def noisyScore (law : NoisyLaw) (n cash : Nat) (m : TypeMass) (act : NoisyChoice)
    (next : TypeMass → Nat → Nat) : Nat :=
  let (a,readBit) := act
  let paid := noisyPrice a + if readBit then law.fee else 0
  if cash < paid || (a == .fork && !law.forkOK m) then 0 else
    let hit := m.times (likelihood law.den law.ch (a,true))
    let miss := m.times (likelihood law.den law.ch (a,false))
    (m.times (law.reward a)).total*law.den^n + if readBit then next hit (cash-paid)+next miss (cash-paid)
                           else law.den*next m (cash-paid)

/-- The supplied panel value is its whole-campaign score at the same scale.
It is zero when its disjoint slots, authorization or all-path funding fail. -/
abbrev PanelValue := Nat → TypeMass → Nat → Nat
def noisyValue (law : NoisyLaw) (panel : PanelValue) : Nat → TypeMass → Nat → Nat
  | 0, _, _ => 0
  | n+1, m, cash =>
      (noisyChoices.map (fun a => noisyScore law n cash m a (noisyValue law panel n))).foldr
        max (panel (n+1) m cash)

inductive ReceiptPolicy where
  | stop | panel
  | ignore (a : NoisyArm) (next : ReceiptPolicy)
  | read (a : NoisyArm) (hit miss : ReceiptPolicy)

def policyScore (law : NoisyLaw) (panel : PanelValue) :
    Nat → ReceiptPolicy → TypeMass → Nat → Nat
  | 0, _, _, _ => 0
  | _+1, .stop, _, _ => 0
  | n+1, .panel, m, cash => panel (n+1) m cash
  | n+1, .ignore a k, m, cash =>
      noisyScore law n cash m (a,false) (policyScore law panel n k)
  | n+1, .read a yes no, m, cash =>
      let paid := noisyPrice a + law.fee
      if cash < paid || (a == .fork && !law.forkOK m) then 0 else
        let hit := m.times (likelihood law.den law.ch (a,true))
        let miss := m.times (likelihood law.den law.ch (a,false))
        (m.times (law.reward a)).total*law.den^n + (policyScore law panel n yes hit (cash-paid) +
                              policyScore law panel n no miss (cash-paid))

private theorem folded_max (xs : List Nat) (z : Nat) :
    z ≤ xs.foldr max z ∧ ∀ x ∈ xs, x ≤ xs.foldr max z := by
  induction xs with
  | nil => simp
  | cons h t ih =>
    simp only [List.foldr_cons,List.mem_cons]
    exact ⟨Nat.le_trans ih.1 (Nat.le_max_right ..), fun x hx => hx.elim
      (fun e => e ▸ Nat.le_max_left ..) (fun e => Nat.le_trans (ih.2 x e) (Nat.le_max_right ..))⟩

theorem receipt_policy_bound (law : NoisyLaw) (panel : PanelValue) (n : Nat)
    (k : ReceiptPolicy) (m : TypeMass) (cash : Nat) :
    policyScore law panel n k m cash ≤ noisyValue law panel n m cash := by
  induction n generalizing k m cash with
  | zero => exact Nat.le_refl _
  | succ n ih =>
    let score := fun a => noisyScore law n cash m a (noisyValue law panel n)
    have bound := folded_max (noisyChoices.map score) (panel (n+1) m cash)
    have member (a : NoisyArm) (b : Bool) : score (a,b) ≤ noisyValue law panel (n+1) m cash := by
      apply bound.2
      apply List.mem_map.mpr
      exact ⟨(a,b), by cases a <;> cases b <;> decide, rfl⟩
    cases k with
    | stop => exact Nat.zero_le _
    | panel => exact bound.1
    | ignore a k =>
      apply Nat.le_trans _ (member a false)
      simp only [policyScore,score,noisyScore,Bool.false_eq_true,ite_false]
      split
      · exact Nat.le_refl _
      · exact Nat.add_le_add_left (Nat.mul_le_mul_left _ (ih k _ _)) _
    | read a yes no =>
      apply Nat.le_trans _ (member a true)
      simp only [policyScore,score,noisyScore,ite_true]
      split
      · exact Nat.le_refl _
      · exact Nat.add_le_add_left (Nat.add_le_add (ih yes _ _) (ih no _ _)) _

private theorem max_from_menu (xs : List Nat) (z : Nat) :
    xs.foldr max z = z ∨ xs.foldr max z ∈ xs := by
  induction xs with
  | nil => exact Or.inl rfl
  | cons h t ih =>
    simp only [List.foldr_cons,List.mem_cons]
    by_cases le : h ≤ t.foldr max z
    · rw [Nat.max_eq_right le]
      exact ih.imp_right Or.inr
    · exact Or.inr (Or.inl (Nat.max_eq_left (by omega)))

theorem receipt_policy_attains (law : NoisyLaw) (panel : PanelValue) (n : Nat)
    (m : TypeMass) (cash : Nat) : ∃ k, policyScore law panel n k m cash = noisyValue law panel n m cash := by
  induction n generalizing m cash with
  | zero => exact ⟨.stop,rfl⟩
  | succ n ih =>
    let score := fun a => noisyScore law n cash m a (noisyValue law panel n)
    rcases max_from_menu (noisyChoices.map score) (panel (n+1) m cash) with hp | h
    · exact ⟨.panel,hp.symm⟩
    obtain ⟨⟨a,readBit⟩,_,eq⟩ := List.mem_map.mp h
    change score (a,readBit) = noisyValue law panel (n+1) m cash at eq
    rw [← eq]
    cases readBit with
    | false =>
      obtain ⟨k,hk⟩ := ih m (cash-noisyPrice a)
      exact ⟨.ignore a k, by simp [score,policyScore,noisyScore,hk]⟩
    | true =>
      obtain ⟨yes,hy⟩ := ih (m.times (likelihood law.den law.ch (a,true))) (cash-(noisyPrice a+law.fee))
      obtain ⟨no,hn⟩ := ih (m.times (likelihood law.den law.ch (a,false))) (cash-(noisyPrice a+law.fee))
      exact ⟨.read a yes no, by simp [score,policyScore,noisyScore,hy,hn]⟩

def TypeMass.scale (k : Nat) (m : TypeMass) : TypeMass := ⟨k*m.good,k*m.other⟩

private theorem scale_times (k : Nat) (m l : TypeMass) :
    (m.scale k).times l = (m.times l).scale k := by
  simp [TypeMass.times,TypeMass.scale,Nat.mul_assoc]

private theorem scale_total (k : Nat) (m : TypeMass) : (m.scale k).total = k*m.total := by
  simp [TypeMass.scale,TypeMass.total,Nat.mul_add]

/-- Normalizing the two posterior weights preserves every funded policy's
expected score. The authorization is a function of odds and the macro is
an expected score on the same mass scale. -/
theorem noisy_policy_scale (law : NoisyLaw) (panel : PanelValue) (k : Nat)
    (guardEq : ∀ m, law.forkOK (m.scale k) = law.forkOK m)
    (blockEq : ∀ n m c, panel n (m.scale k) c = k*panel n m c)
    (n : Nat) (policy : ReceiptPolicy) (m : TypeMass) (c : Nat) :
    policyScore law panel n policy (m.scale k) c = k*policyScore law panel n policy m c := by
  induction n generalizing policy m c with
  | zero => simp [policyScore]
  | succ n ih =>
    cases policy with
    | stop => simp [policyScore]
    | panel => exact blockEq _ _ _
    | ignore a next =>
      simp only [policyScore,noisyScore,guardEq,scale_times,scale_total,Bool.false_eq_true,ite_false]
      split
      · simp
      · rw [ih,Nat.mul_add]; ac_rfl
    | read a yes no =>
      simp only [policyScore,guardEq,scale_times,scale_total]
      split
      · simp
      · rw [ih,ih,Nat.mul_add,Nat.mul_add]; ac_rfl

theorem noisy_value_scale (law : NoisyLaw) (panel : PanelValue) (k : Nat)
    (guardEq : ∀ m, law.forkOK (m.scale k) = law.forkOK m)
    (blockEq : ∀ n m c, panel n (m.scale k) c = k*panel n m c)
    (n : Nat) (m : TypeMass) (c : Nat) :
    noisyValue law panel n (m.scale k) c = k*noisyValue law panel n m c := by
  obtain ⟨a,ha⟩ := receipt_policy_attains law panel n m c
  obtain ⟨b,hb⟩ := receipt_policy_attains law panel n (m.scale k) c
  have scale := noisy_policy_scale law panel k guardEq blockEq n
  apply Nat.le_antisymm
  · rw [← hb,scale]
    exact Nat.mul_le_mul_left _ (receipt_policy_bound law panel n b m c)
  · rw [← ha,← scale]
    exact receipt_policy_bound law panel n a (m.scale k) c

def smallNoise (fee : Nat) : NoisyLaw :=
  let ch : Channel := fun | .keep => ⟨4,7⟩ | .later => ⟨6,3⟩ | .fork => ⟨9,1⟩
  ⟨10, ch, ch, fee, fun _ => true⟩

def noBlock : PanelValue := fun _ _ _ => 0

def winningChoices (fee n cash : Nat) (m : TypeMass) :=
  noisyChoices.filter fun a =>
    noisyScore (smallNoise fee) n cash m a (noisyValue (smallNoise fee) noBlock n) ==
    noisyValue (smallNoise fee) noBlock (n+1) m cash

theorem noisy_first_fork :
    posteriorMass 10 (smallNoise 1).ch ⟨1,4⟩ (List.replicate 3 (.keep,false)) = ⟨216,108⟩ ∧
    winningChoices 1 2 20 ⟨1,1⟩ = [(.keep,true)] ∧
    winningChoices 1 1 14 ⟨2,1⟩ = [(.fork,true)] ∧
    winningChoices 1 1 13 ⟨2,1⟩ = [(.later,true)] ∧
    winningChoices 2 1 14 ⟨2,1⟩ = [(.later,true)] := by decide

def weakD := 10000000
def weakP := 500000
def weakHi := 501000
def weakForkG := 9000000
def weakForkB := 100000
def weakDen := weakD^75
def weakGrant := nearHits weakD (weakD-weakP) 25 * nearHits weakD (weakD-(weakP+1)) 25 *
  nearHits weakD weakForkG 25
def weakEarly (priorNumerator : Nat) :=
  25*(weakForkB*weakD + (weakForkG-weakForkB)*priorNumerator - weakP*weakD)*weakDen

/-- Each selected likelihood ratio on the weak channel is at most
500001/500000. This bound also applies to histories selected adaptively. -/
theorem likelihood_envelope (xs : List ArmBit) (ch : Channel) (d u v : Nat)
    (row : ∀ r ∈ xs, (likelihood d ch r).good*v ≤ (likelihood d ch r).other*u) :
    (posteriorMass d ch ⟨1,19⟩ xs).good * (19*v^xs.length) ≤
      (posteriorMass d ch ⟨1,19⟩ xs).other * u^xs.length := by
  have h : (xs.map (fun r => (likelihood d ch r).good)).prod * v^xs.length ≤
      (xs.map (fun r => (likelihood d ch r).other)).prod * u^xs.length := by
    induction xs with
    | nil => simp
    | cons x xs ih =>
      have step := Nat.mul_le_mul (row x (by simp)) (ih (fun r hr => row r (by simp [hr])))
      simp only [List.map_cons,List.prod_cons,List.length_cons,Nat.pow_succ]
      simpa only [Nat.mul_assoc,Nat.mul_left_comm,Nat.mul_comm] using step
  simp only [chosen_factorization,Nat.one_mul]
  simpa only [Nat.mul_assoc,Nat.mul_left_comm,Nat.mul_comm] using Nat.mul_le_mul_left 19 h

theorem weak_posterior_ceiling : ∀ k : Fin 117,
    (weakD-weakHi)*(weakP+1)^k.val ≤ 19*weakHi*weakP^k.val := by decide

theorem weak_history_cap (m : TypeMass) (k : Fin 117)
    (odds : m.good*(19*weakP^k.val) ≤ m.other*(weakP+1)^k.val) :
    weakD*m.good ≤ weakHi*m.total := by
  have bound : (weakD-weakHi)*m.good ≤ weakHi*m.other := by
    apply Nat.le_of_mul_le_mul_left (c := 19*weakP^k.val) _ (Nat.mul_pos (by decide) (Nat.pow_pos (by decide)))
    calc
      _ = (weakD-weakHi)*(m.good*(19*weakP^k.val)) := by ac_rfl
      _ ≤ (weakD-weakHi)*(m.other*(weakP+1)^k.val) := Nat.mul_le_mul_left _ odds
      _ = m.other*((weakD-weakHi)*(weakP+1)^k.val) := by ac_rfl
      _ ≤ m.other*(19*weakHi*weakP^k.val) := Nat.mul_le_mul_left _ (weak_posterior_ceiling k)
      _ = _ := by ac_rfl
  simp only [weakD,weakHi,TypeMass.total,Nat.mul_add] at *
  omega

/-- An arbitrary direct prefix may stop and commission on either factual
outcome. A leaf is a priced campaign (including the no-purchase alternative).
Mass uses any common finite trajectory denominator, scores a fixed common
success scale. An unread result is a direct step with the same next policy. -/
inductive WaitTree where
  | finish (mass score : Nat)
  | direct (immediate : Nat) (yes no : WaitTree)

def WaitTree.mass : WaitTree → Nat
  | .finish m _ => m
  | .direct _ y n => y.mass+n.mass

def WaitTree.score : WaitTree → Nat
  | .finish _ s => s
  | .direct now y n => now+(y.score+n.score)

def WaitTree.priced (rate : Nat) (limit : Nat → Nat) : Nat → WaitTree → Prop
  | n, .finish m s => s ≤ m*limit n
  | 0, .direct .. => False
  | n+1, .direct now y z => now ≤ (y.mass+z.mass)*rate ∧
      y.priced rate limit n ∧ z.priced rate limit n

theorem adaptive_wait_envelope (rate : Nat) (limit : Nat → Nat)
    (step : ∀ n, rate+limit n ≤ limit (n+1)) (n : Nat) (t : WaitTree)
    (priced : t.priced rate limit n) : t.score ≤ t.mass*limit n := by
  induction t generalizing n with
  | finish => cases n <;> exact priced
  | direct now y z iy iz =>
    cases n with
    | zero => exact False.elim priced
    | succ n =>
      obtain ⟨early,py,pz⟩ := priced
      calc
        _ ≤ (y.mass+z.mass)*rate + (y.mass*limit n + z.mass*limit n) :=
          Nat.add_le_add early (Nat.add_le_add (iy n py) (iz n pz))
        _ = (y.mass+z.mass)*(rate+limit n) := by rw [Nat.mul_add, Nat.add_mul _ _ (limit n)]
        _ ≤ _ := Nat.mul_le_mul_left _ (step n)

def weakDirectRate := (weakP+1)*weakD*weakDen
def weakPremium := weakEarly weakHi
def weakExtra := (weakForkG-weakP)*weakHi*weakGrant
def weakWait (n : Nat) := n*weakDirectRate+weakPremium+(n-75)*weakExtra

theorem weak_wait_step (n : Nat) : weakDirectRate + weakWait n ≤ weakWait (n+1) := by
  have h := Nat.mul_le_mul_right weakExtra (show n-75 ≤ n+1-75 by omega)
  simp only [weakWait,Nat.succ_mul]
  omega

/-- A newly commissioned panel uses 25 exploratory forks and 50 direct
actions. At v later offers the probability of a grant in G is weakGrant /
weakDen. Non-grants take a direct action. The leaf bound uses the calibrated
posterior ceiling at the stopping history, even if the prefix was adaptive. -/
theorem weak_wait_leaf (m g v : Nat) (posterior : weakD*g ≤ m*weakHi) :
    m*((50+v)*weakDirectRate+25*weakForkB*weakD*weakDen) +
      (weakD*g)*(25*(weakForkG-weakForkB)*weakDen+v*(weakForkG-weakP)*weakGrant)
      ≤ m*weakWait (75+v) := by
  have base : 25*weakForkB*weakD*weakDen+25*weakHi*(weakForkG-weakForkB)*weakDen ≤
      25*weakDirectRate+weakPremium := by decide
  calc
    _ ≤ m*((50+v)*weakDirectRate+25*weakForkB*weakD*weakDen) +
        (m*weakHi)*(25*(weakForkG-weakForkB)*weakDen+v*(weakForkG-weakP)*weakGrant) :=
      Nat.add_le_add_left (Nat.mul_le_mul_right _ posterior) _
    _ = m*((50+v)*weakDirectRate +
        (25*weakForkB*weakD*weakDen + 25*weakHi*(weakForkG-weakForkB)*weakDen) + v*weakExtra) := by
      unfold weakExtra
      simp only [Nat.mul_add]
      ac_rfl
    _ ≤ m*((50+v)*weakDirectRate + (25*weakDirectRate+weakPremium) + v*weakExtra) :=
      Nat.mul_le_mul_left _ (Nat.add_le_add_right (Nat.add_le_add_left base _) _)
    _ = _ := by
      apply congrArg (m * ·)
      simp only [weakWait,Nat.add_mul,Nat.add_sub_cancel_left]
      omega

theorem weak_first_action_bound (m now : Nat) (tail : WaitTree)
    (mass : tail.mass = m) (first : now ≤ m*weakDirectRate)
    (priced : tail.priced weakDirectRate weakWait 115) :
    now+tail.score ≤ m*(weakDirectRate+weakWait 115) := by
  rw [Nat.mul_add]
  have h := adaptive_wait_envelope _ _ weak_wait_step 115 tail priced
  rw [mass] at h
  exact Nat.add_le_add first h

/-- The fork itself has 1% false positives and 10% false negatives.
In G all three bands must pass; in B conservatively charge every high fork
band as a false grant. Scale d²*d^75; keep the loss on the left. -/
theorem weak_panel_strict_margin :
    weakDirectRate+weakWait 115 + 41*(weakD-weakP)*weakP*weakD^50*nearHits weakD weakForkB 25 <
    116*weakP*weakD*weakDen + weakEarly weakP + 41*(weakForkG-weakP)*weakP*weakGrant ∧
    1+575+41*9+2 ≤ 950 := by decide

theorem shadow_panel_cost (fee : Nat) (cheap : fee ≤ 2) :
    25*(8+5+4)+75*fee ≤ 575 := by omega

/-- Per selected arm, two factual bit counts each for labeled G, labeled B
and unresolved reference labels. An unknown type is shared by its own
observation; the two conditional rates use complementary allocations. -/
structure PartialArm where
  gh : Nat
  gm : Nat
  bh : Nat
  bm : Nat
  uh : Nat
  um : Nat
  deriving DecidableEq

def PartialArm.counts (a : PartialArm) (x y : Nat) (good : Bool) : Nat × Nat :=
  if good then (a.gh+x,a.gm+y) else (a.bh+(a.uh-x),a.bm+(a.um-y))

def rateLE (hits misses hits' misses' : Nat) :=
  hits*(hits'+misses') ≤ hits'*(hits+misses)

private theorem rate_sandwich {h m H M : Nat} (more : h ≤ H) (less : M ≤ m) :
    rateLE h m H M := by
  unfold rateLE
  simp only [Nat.mul_add]
  rw [Nat.mul_comm h H]
  exact Nat.add_le_add_left (Nat.mul_le_mul more less) _

theorem partial_factual_bounds (a : PartialArm) (x y : Nat) (hx : x ≤ a.uh) (hy : y ≤ a.um)
    (good : Bool) :
    let p := a.counts x y good
    let h := if good then a.gh else a.bh
    let m := if good then a.gm else a.bm
    rateLE h (m+a.um) p.1 p.2 ∧ rateLE p.1 p.2 (h+a.uh) m := by
  cases good <;> simp only [PartialArm.counts,ite_false,ite_true,Bool.false_eq_true]
  all_goals constructor <;> apply rate_sandwich <;> omega

theorem partial_corners_attained (a : PartialArm) :
    a.counts 0 a.um true = (a.gh,a.gm+a.um) ∧
    a.counts a.uh 0 true = (a.gh+a.uh,a.gm) ∧
    a.counts 0 a.um false = (a.bh+a.uh,a.bm) ∧
    a.counts a.uh 0 false = (a.bh,a.bm+a.um) := by simp [PartialArm.counts]

theorem unresolved_polarity_matters :
    let h : PartialArm := ⟨1,1,1,1,2,0⟩
    let m : PartialArm := ⟨1,1,1,1,0,2⟩
    h.uh+h.um = m.uh+m.um ∧ h.counts 2 0 true = (3,1) ∧
      m.counts 0 0 true = (1,1) ∧ m.counts 0 2 true = (1,3) := by decide

/-- The squared-deviation test on n trials never needs a normal
approximation. k/n is a selected, reference-labeled receipt frequency,
p/d the candidate population hit rate. Empty cells accept every law. -/
def gap (a b : Nat) := (a-b)+(b-a)

def countBand (d p n k : Nat) : Bool :=
  decide ((gap (k*d) (n*p))^2 ≤ 120*n*p*(d-p))

/-- Fixed-look weighted Markov inequality. The sampling premise is the
conditional binomial second moment in integer units, valid at fixed n for
independent roots in a representative arm/type cell. -/
theorem cell_error_control (ws : List W) (w k : W → Nat) (d p n : Nat)
    (moment : (ws.map (fun z => w z*(gap (k z*d) (n*p))^2)).sum ≤
      (ws.map w).sum * (n*p*(d-p))) :
    120*mass ws w (fun z => !countBand d p n (k z)) ≤ (ws.map w).sum := by
  let v := n*p*(d-p)
  let sq := fun z => (gap (k z*d) (n*p))^2
  have row (z : W) :
      (120*v+1)*(if !(countBand d p n (k z)) then w z else 0) ≤ w z*sq z := by
    by_cases h : sq z ≤ 120*v
    · have he : countBand d p n (k z) = true := by
        simpa [sq,v,countBand,Nat.mul_assoc] using h
      simp [he]
    · have hh : 120*v+1 ≤ sq z := by omega
      have he : countBand d p n (k z) = false := by
        simpa [sq,v,countBand,Nat.mul_assoc] using h
      simp only [he,Bool.not_false,ite_true]
      simpa [Nat.mul_comm] using Nat.mul_le_mul_left (w z) hh
  have sumBound (xs : List W) :
      (120*v+1)*mass xs w (fun z => !countBand d p n (k z)) ≤
      (xs.map (fun z => w z*sq z)).sum := by
    induction xs with
    | nil => simp [mass]
    | cons z zs ih =>
      simpa [mass,Nat.mul_add] using Nat.add_le_add (row z) ih
  have h := Nat.le_trans (sumBound ws) moment
  change (120*v+1)*_ ≤ _*v at h
  by_cases hz : v = 0
  · simp [hz] at h
    simp [h]
  · apply Nat.le_of_mul_le_mul_left (c := v) _ (by omega)
    calc
      _ = (120*v)*mass ws w _ := by ac_rfl
      _ ≤ _ := Nat.mul_le_mul_right _ (Nat.le_succ _)
      _ ≤ _ := by simpa [Nat.mul_comm] using h

/-- Unnormalized IID binomial second moment. One hit adds d-p and one
miss subtracts p. The offset lets the induction retain the cross terms. -/
def calibrationMoment (d p : Int) : Nat → Int → Int
  | 0, z => z^2
  | n+1, z => p*calibrationMoment d p n (z+d-p)+(d-p)*calibrationMoment d p n (z-p)

theorem binomial_calibration_moment (d p : Int) (n : Nat) (z : Int) :
    calibrationMoment d p n z = d^n*(z^2+(n:Int)*p*(d-p)) := by
  induction n generalizing z with
  | zero => simp [calibrationMoment]
  | succ n ih =>
    simp only [calibrationMoment,ih,Int.natCast_succ,Int.pow_succ]
    grind

/-- To exclude a whole range of rational rates, bound its hit and miss
numerators separately and compare the squared distance to the variance. -/
private theorem exclude_rate_box {d p k n scale hi miss maxN minK : Nat}
    (hd : 0 < d) (hp : p*scale ≤ hi*d) (hm : (d-p)*scale ≤ miss*d)
    (hn : n ≤ maxN) (hk : minK ≤ k)
    (strict : 120*maxN*hi*miss < (minK*scale-maxN*hi)^2) :
    countBand d p n k = false := by
  have obs : (minK*scale)*d ≤ (k*d)*scale := by
    calc
      _ = (minK*d)*scale := by ac_rfl
      _ ≤ _ := Nat.mul_le_mul_right _ (Nat.mul_le_mul_right _ hk)
  have mean : (n*p)*scale ≤ (maxN*hi)*d := by
    calc
      _ = n*(p*scale) := by ac_rfl
      _ ≤ maxN*(hi*d) := Nat.mul_le_mul hn hp
      _ = _ := by ac_rfl
  have gapLower : (minK*scale-maxN*hi)*d ≤ gap (k*d) (n*p)*scale := by
    unfold gap
    rw [Nat.sub_mul,Nat.add_mul,Nat.sub_mul,Nat.sub_mul]
    omega
  have varUpper : (120*n*p*(d-p))*scale^2 ≤ (120*maxN*hi*miss)*d^2 := by
    calc
      _ = 120*n*(p*scale)*((d-p)*scale) := by simp only [Nat.pow_two]; ac_rfl
      _ ≤ 120*maxN*(hi*d)*(miss*d) := Nat.mul_le_mul
        (Nat.mul_le_mul (Nat.mul_le_mul_left 120 hn) hp) hm
      _ = _ := by simp only [Nat.pow_two]; ac_rfl
  apply decide_eq_false_iff_not.mpr
  intro accepted
  have small := Nat.mul_le_mul_right (scale^2) accepted
  have big := Nat.pow_le_pow_left gapLower 2
  rw [Nat.mul_pow,Nat.mul_pow] at big
  have h := Nat.mul_lt_mul_of_pos_right strict (Nat.pow_pos (n := 2) hd)
  omega

theorem population_defer_floor {d p k n : Nat} (hd : 0 < d) (hp : p ≤ d)
    (hn : n ≤ 10000001) (hk : 500000 ≤ k) (accepted : countBand d p n k = true) :
    4925*d ≤ p*100000 := by
  apply Classical.byContradiction
  intro contrary
  have below : p*100000 < 4925*d := by omega
  by_cases first : p*100000 ≤ 4900*d
  · have he := exclude_rate_box (scale := 100000) (hi := 4900) (miss := 100000)
      hd first (by rw [Nat.sub_mul]; omega) hn hk (by decide)
    simp [he] at accepted
  · have he := exclude_rate_box (scale := 100000) (hi := 4925) (miss := 95100)
      hd (Nat.le_of_lt below) (by rw [Nat.sub_mul]; omega) hn hk (by decide)
    simp [he] at accepted

theorem partial_joint_coverage (ws : List W) (w : W → Nat) (bad : W → Bool)
    (cells : List (W → Bool)) (six : cells.length ≤ 6)
    (projection : ∀ z, bad z = true → cells.any (fun f => f z) = true)
    (tails : ∀ e ∈ cells, 120*mass ws w e ≤ (ws.map w).sum) :
    20*mass ws w bad ≤ (ws.map w).sum := by
  have mono (xs : List W) : mass xs w bad ≤ mass xs w (fun z => cells.any (fun f => f z)) := by
    induction xs with
    | nil => simp [mass]
    | cons z zs ih =>
      cases h : bad z
      · simpa [mass,h] using Nat.le_trans ih (Nat.le_add_left _ _)
      · simpa only [mass,List.map_cons,List.sum_cons,h,projection z h,ite_true] using Nat.add_le_add_left ih (w z)
  exact Nat.le_trans (Nat.mul_le_mul_left _ (mono ws)) (simultaneous_95 ws w cells six _ tails)

/-- Reversing two unread, funded actions leaves the conditional reward
unchanged even when the likelihoods are unknown. Both cuts must permit
the same ordinary fork. The first action cannot leak its bit for free. -/
theorem unread_order (law : NoisyLaw) (m : TypeMass) (a b : NoisyArm) (cash : Nat)
    (fits : noisyPrice a+noisyPrice b ≤ cash) (openCut : law.forkOK m = true) :
    let seq x y := ReceiptPolicy.ignore x (.ignore y .stop)
    policyScore law noBlock 2 (seq a b) m cash = policyScore law noBlock 2 (seq b a) m cash := by
  have h1 : ¬cash < noisyPrice a := by omega
  have h2 : ¬cash < noisyPrice b := by omega
  have h3 : ¬cash-noisyPrice a < noisyPrice b := by omega
  have h4 : ¬cash-noisyPrice b < noisyPrice a := by omega
  simp [policyScore,noisyScore,openCut,h1,h2,h3,h4,Nat.mul_comm,Nat.add_comm]

/-- If the only funded second service after a paid read is defer, always
deferring earns at least as much as dropping that service on some bits.
Its conditional expectation equals the deferred reward before the read. -/
theorem one_followup_read (m hit reward : TypeMass) (d : Nat) (hg : hit.good ≤ d)
    (hb : hit.other ≤ d) :
    ((m.times hit).times reward).total +
    ((m.times ⟨d-hit.good,d-hit.other⟩).times reward).total = d*(m.times reward).total := by
  have g : hit.good + (d-hit.good) = d := by omega
  have b : hit.other + (d-hit.other) = d := by omega
  unfold TypeMass.total TypeMass.times
  calc
    _ = (hit.good+(d-hit.good))*(m.good*reward.good) +
        (hit.other+(d-hit.other))*(m.other*reward.other) := by
      simp only [Nat.add_mul]; ac_rfl
    _ = _ := by rw [g,b,Nat.mul_add]

def partialShort : NoisyArm → PartialArm
  | .keep => ⟨4,5,6,3,1,1⟩
  | .later => ⟨5,4,3,6,1,1⟩
  | .fork => ⟨8,1,1,8,1,1⟩

/-- Denominators in this finite reference design are 9, 10 or 11. -/
def completedPair (a : PartialArm) (i : Fin 4) : TypeMass :=
  let pos := a.counts (i.val/2) (i.val%2) true
  let neg := a.counts (i.val/2) (i.val%2) false
  ⟨990*pos.1/(pos.1+pos.2),990*neg.1/(neg.1+neg.2)⟩

def partialShortLaw (k l f : Fin 4) : NoisyLaw :=
  let ch : Channel := fun a => completedPair (partialShort a) (match a with
    | .keep => k | .later => l | .fork => f)
  ⟨990,ch,ch,1,fun _ => true⟩

def threeMissMass (law : NoisyLaw) :=
  posteriorMass law.den law.ch ⟨1,4⟩ (List.replicate 3 (.keep,false))

def keepThenDirect := ReceiptPolicy.read .keep (.ignore .keep .stop) (.ignore .later .stop)

theorem partial_keep_guarantee : ∀ k l f : Fin 4,
    let law := partialShortLaw k l f
    let m := threeMissMass law
    101*(m.total*990^2) ≤ 100*policyScore law noBlock 2 keepThenDirect m 13 := by decide

def forcedFirst (law : NoisyLaw) (a : NoisyArm) (cash : Nat) :=
  let m := threeMissMass law
  let next := noisyValue law noBlock 1
  max (noisyScore law 1 cash m (a,false) next) (noisyScore law 1 cash m (a,true) next)

/-- Even an oracle of the fixed law after choosing a first arm cannot
beat these bounds in the indicated observationally compatible worlds. -/
theorem partial_first_reversal :
    let forkLaw := partialShortLaw 2 0 3
    let laterLaw := partialShortLaw 2 2 0
    let labelLaw := partialShortLaw 1 1 0
    377190 * forcedFirst forkLaw .fork 13 = 343349*(threeMissMass forkLaw).total*990^2 ∧
    3810 * forcedFirst laterLaw .later 13 = 3679*(threeMissMass laterLaw).total*990^2 ∧
    noisyValue labelLaw noBlock 2 (threeMissMass labelLaw) 10 = (threeMissMass labelLaw).total*990^2 ∧
    2+3*(5+1)+1+13 = 34 ∧ 3*54+1 > 34 := by decide

def partialForkFrame : PartialArm := ⟨70,10,100,9880,20,20⟩
theorem long_indistinguishable :
    partialForkFrame.counts 20 0 true = (90,10) ∧ partialForkFrame.counts 20 0 false = (100,9900) ∧
    partialForkFrame.counts 0 20 true = (70,30) ∧ partialForkFrame.counts 0 20 false = (120,9880) := by decide

/-- After any one fresh reference label at price 3, either bit can still
have either label in a completion with fork rates at most .71 and .0121.
Even ignoring both direct-band guards, that panel falls below all-defer. -/
theorem one_label_panel_ceiling :
    let d := weakD
    let fg := 7100000
    let fb := 121000
    let u := 500003
    (25*(fg+19*fb+40*u)+41*20*u)*d^25+41*fg*nearHits d fg 25 <
      116*20*weakP*d^25 ∧
    1+3+2+575+41*9 = 950 ∧ 1+6+2+575+41*9 > 950 := by decide

/-- Binary paired votes. Counts exclude abstentions from this identity only. -/
theorem paired_error_balance (bothRight onlyFirstWrong onlySecondWrong bothWrong : Nat) :
    (onlyFirstWrong+bothWrong) + (onlySecondWrong+bothWrong) =
      (onlyFirstWrong+onlySecondWrong) + 2*bothWrong ∧
    onlyFirstWrong+onlySecondWrong + ((onlyFirstWrong+bothWrong)+(onlySecondWrong+bothWrong)) ≤
      2*(bothRight+onlyFirstWrong+onlySecondWrong+bothWrong) := by omega

/-- One joint vote/receipt cell. The reference returned g positive and b
negative labels and u are unresolved. An external contract allows at most
e wrong returned labels in this cell, even under perfectly correlated error.
Projection onto the number z of true G roots is sharp in both directions. -/
theorem bounded_ref_projection (g b u e z : Nat) :
    (∃ fp fn free : Nat, fp ≤ g ∧ fn ≤ b ∧ free ≤ u ∧ fp+fn ≤ e ∧
      z = g-fp+fn+free) ↔ z ≤ g+b+u ∧ g ≤ z+e ∧ z ≤ g+u+e := by
  constructor
  · rintro ⟨fp,fn,free,hp,hn,hu,he,hz⟩
    omega
  · rintro ⟨hn,hl,hh⟩
    by_cases low : z < g
    · exact ⟨g-z,0,0,by omega,by omega,by omega,by omega,by omega⟩
    by_cases high : g+u < z
    · exact ⟨0,z-(g+u),u,by omega,by omega,by omega,by omega,by omega⟩
    exact ⟨0,0,z-g,by omega,by omega,by omega,by omega,by omega⟩

/-- H/M are factual hit/miss totals for one chosen arm. The cell projection
gives intervals on true G hits h and misses m. The FNR in G and the FPR
in B use complementary counts from this same completion. -/
theorem paired_receipt_rates (H M lh uh lm um h m : Nat)
    (hh : lh ≤ h ∧ h ≤ uh ∧ uh ≤ H) (hm : lm ≤ m ∧ m ≤ um ∧ um ≤ M) :
    rateLE lm uh m h ∧ rateLE m h um lh ∧
    rateLE (H-uh) (M-lm) (H-h) (M-m) ∧ rateLE (H-h) (M-m) (H-lh) (M-um) := by
  obtain ⟨_,_,_⟩ := hh
  obtain ⟨_,_,_⟩ := hm
  refine ⟨?_,?_,?_,?_⟩ <;> apply rate_sandwich <;> omega

/-- If latent and reported positive margins match, false positives and
false negatives must pair. A single pooled error allowance can be stronger
than allocating its full value to each vote cell. -/
theorem paired_margin_parity (tp fp fn e : Nat) (margin : tp+fp = tp+fn)
    (warrant : fp+fn ≤ e) : fp = fn ∧ 2*fp ≤ e := by omega

/-- A pair of concordant cells (two positives GG, two negatives BB).
The discordant positive and negative were adjudicated G and B respectively.
Flipping all four concordant truths preserves the three G / three B margin.
Observed confusion against true type goes from zero errors to four. -/
theorem disagreement_only_ambiguity :
    let a : PartialArm := ⟨1,0,0,1,2,2⟩
    a.counts 2 0 true = (3,0) ∧ a.counts 2 0 false = (0,3) ∧
    a.counts 0 2 true = (1,2) ∧ a.counts 0 2 false = (2,1) := by decide

def unanchoredShortLaw : NoisyLaw :=
  let ch : Channel := fun _ => ⟨1,0⟩
  ⟨1,ch,ch,1,fun _ => true⟩

/-- Same 20 factual rows per arm, now without certified types. Allocate
all hits to G, all misses to B. The conditional history has positive mass.
Even an oracle of this law cannot earn a success on either remaining cut. -/
theorem paired_short_reversal :
    (∀ a : NoisyArm, let s := partialShort a
      0 < s.gh+s.bh+s.uh ∧ 0 < s.gm+s.bm+s.um ∧
      s.gh+s.bh+s.uh+s.gm+s.bm+s.um = 20) ∧
    (threeMissMass unanchoredShortLaw).good = 0 ∧
    (threeMissMass unanchoredShortLaw).other = 4 ∧
    (∀ cash ∈ [13,12,10,9], noisyValue unanchoredShortLaw noBlock 2
      (threeMissMass unanchoredShortLaw) cash = 0) := by
  refine ⟨?_, by decide, by decide, ?_⟩
  · intro a
    cases a <;> decide
  · intro cash hc
    simp only [List.mem_cons,List.not_mem_nil,or_false] at hc
    rcases hc with h|h|h|h <;> subst cash <;> decide

/-- Target G:B odds 1:19. For any empirical split of the archive,
(hits / all roots) / 20 is a lower bound on target defer success.
Rates g/d and b/d are linked to the *same* factual hit count. -/
theorem paired_defer_floor (ng nb hits g b d : Nat)
    (empirical : hits*d = ng*g+nb*b) :
    hits*d ≤ (ng+nb)*(g+19*b) := by
  rw [empirical,Nat.add_mul]
  apply Nat.add_le_add
  · exact Nat.mul_le_mul_left _ (by omega)
  · exact Nat.mul_le_mul_left _ (by omega)

private theorem paired_cell_slack {d p n k : Nat} (hn : n ≤ 20000000)
    (hp : p ≤ d) (band : countBand d p n k = true) : k*d ≤ n*p+49000*d := by
  have obs : (gap (k*d) (n*p))^2 ≤ 120*n*p*(d-p) := of_decide_eq_true band
  have cap : (gap (k*d) (n*p))^2 ≤ (49000*d)^2 := calc
    _ ≤ _ := obs
    _ ≤ 120*20000000*d*d :=
      Nat.mul_le_mul (Nat.mul_le_mul (Nat.mul_le_mul_left _ hn) hp) (Nat.sub_le _ _)
    _ = (120*20000000)*d^2 := by simp only [Nat.pow_two]; ac_rfl
    _ ≤ 49000^2*d^2 := Nat.mul_le_mul_right _ (by decide)
    _ = _ := (Nat.mul_pow ..).symm
  have diff : gap (k*d) (n*p) ≤ 49000*d := by
    apply Nat.le_of_not_lt
    intro h
    have bad := Nat.pow_lt_pow_left h (by decide : 2 ≠ 0)
    omega
  unfold gap at diff
  omega

/-- The same fixed-look six-cell confidence set can be projected even
with no trusted labels. Testing a law requires a single completion across
all cells. Defer's two observed cells together must explain 1,000,001 hits. -/
theorem paired_population_floor (ng nb kg kb g b d : Nat) (hd : 0 < d)
    (hdg : g ≤ d) (hdb : b ≤ d) (roots : ng+nb = 20000000) (hits : kg+kb = 1000001)
    (cg : countBand d g ng kg = true) (cb : countBand d b nb kb = true) :
    45*d ≤ 1000*(g+19*b) := by
  have a := paired_cell_slack (by omega : ng ≤ 20000000) hdg cg
  have z := paired_cell_slack (by omega : nb ≤ 20000000) hdb cb
  have obs : 1000001*d ≤ ng*g+nb*b+98000*d := by
    rw [← hits,Nat.add_mul]
    omega
  apply Nat.le_of_not_lt
  intro small
  have hg : 1000*g ≤ 45*d := by omega
  have hb : 1000*b ≤ 45*d := by omega
  have mean : (ng*g+nb*b)*1000 ≤ 20000000*(45*d) := calc
    _ = ng*(1000*g)+nb*(1000*b) := by rw [Nat.add_mul]; ac_rfl
    _ ≤ ng*(45*d)+nb*(45*d) := Nat.add_le_add (Nat.mul_le_mul_left _ hg) (Nat.mul_le_mul_left _ hb)
    _ = _ := by rw [← Nat.add_mul, roots]
  omega

def pairedDen := 19999999*10099
def pairedDirect := 1000001*10099
def pairedFork := 190*19999999

/-- In the compatible long archive put every hit in G and leave one B
miss per arm. Even giving the best action to each of the 41 suffix offers
cannot match the all-defer floor over every completion. Prefix allocation
is fixed at 25 per action; B contributes zero on every offer. -/
theorem paired_panel_separation :
    19999999*pairedDirect = 1000001*pairedDen ∧
    10099*pairedFork = 190*pairedDen ∧ pairedFork ≤ pairedDirect ∧
    (25*(2*pairedDirect+pairedFork)+41*pairedDirect)*20000000 <
      116*1000001*pairedDen ∧
    (25*(2*pairedDirect+pairedFork)+41*pairedDirect)*1000 < 116*45*pairedDen ∧
    34-2-3*(5+1)-1-1-3 = 9 ∧
    2+1+575+41*9 = 947 ∧ 2+1+1+3+575+41*9 = 951 ∧
    2+116*4 ≤ 950 := by decide

/-- Count ordered draws of distinct roots from an immutable binary frame.
A branch has one successor per remaining root of that color. -/
def drawMass (bad good : Nat) : Nat → (Nat → Nat) → Nat
  | 0, f => f 0
  | n+1, f => good * drawMass bad (good-1) n f +
      bad * drawMass (bad-1) good n (fun x => f (x+1))

def permutations (size : Nat) : Nat → Nat
  | 0 => 1
  | n+1 => size * permutations (size-1) n

theorem audit_uniform_mass (b g n : Nat) :
    drawMass b g n (fun _ => 1) = permutations (b+g) n := by
  induction n generalizing b g with
  | zero => rfl
  | succ n ih =>
    simp only [drawMass, permutations, ih]
    by_cases hb : b = 0
    · subst b; simp
    by_cases hg : g = 0
    · subst g; simp
    rw [show b+(g-1) = b+g-1 by omega, show b-1+g = b+g-1 by omega, Nat.add_mul]
    omega

def auditTail (N E n r : Nat) :=
  drawMass E (N-E) n (fun hits => if hits ≤ r then 1 else 0)

private theorem draw_mono (b g n : Nat) (f h : Nat → Nat)
    (le : ∀ x, x ≤ n → f x ≤ h x) : drawMass b g n f ≤ drawMass b g n h := by
  induction n generalizing b g f h with
  | zero => exact le 0 (by decide)
  | succ n ih =>
    apply Nat.add_le_add
    · exact Nat.mul_le_mul_left _ (ih _ _ _ _ (fun x hx => le x (by omega)))
    · exact Nat.mul_le_mul_left _ (ih _ _ _ _ (fun x hx => le (x+1) (by omega)))

/-- Risk of excluding the actual E with a discrete lower-tail p-value.
The maximal rejected observable count bounds every rejection path.
This holds at one committed look for any pattern of errors on the roots. -/
theorem audit_exact_coverage (b g n scale : Nat) :
    let total := permutations (b+g) n
    let rejects := fun r => decide (scale*auditTail (b+g) b n r ≤ total)
    scale*drawMass b g n (fun r => if rejects r then 1 else 0) ≤ total := by
  let total := permutations (b+g) n
  let rejects := fun r => decide (scale*auditTail (b+g) b n r ≤ total)
  change scale*drawMass b g n (fun r => if rejects r then 1 else 0) ≤ total
  let xs := (List.range (n+1)).filter rejects
  have mem (x : Nat) (hx : x ≤ n) (hr : rejects x = true) : x ∈ xs :=
    List.mem_filter.mpr ⟨List.mem_range.mpr (by omega),hr⟩
  cases hm : xs.max? with
  | none =>
    have empty := List.max?_eq_none_iff.mp hm
    have zeros (b' g' n' : Nat) : drawMass b' g' n' (fun _ => 0) = 0 := by
      induction n' generalizing b' g' with
      | zero => rfl
      | succ n ih => simp [drawMass,ih]
    have bound := draw_mono b g n (fun r => if rejects r then 1 else 0) (fun _ => 0) (by
      intro x hx
      cases hr : rejects x with
      | false => decide
      | true => simpa [empty] using mem x hx hr)
    rw [zeros] at bound
    simp [Nat.le_zero.mp bound]
  | some m =>
    obtain ⟨hin,hmax⟩ := List.max?_eq_some_iff.mp hm
    have endpoint := of_decide_eq_true (List.mem_filter.mp hin).2
    have bound := draw_mono b g n (fun r => if rejects r then 1 else 0)
      (fun r => if r ≤ m then 1 else 0) (by
        intro x hx
        cases hr : rejects x with
        | false => simp
        | true => simp [hmax x (mem x hx hr)])
    exact Nat.le_trans (Nat.mul_le_mul_left scale bound) (by simpa [auditTail] using endpoint)

theorem audit_zero_mass (b g n : Nat) :
    drawMass b g n (fun x => if x ≤ 0 then 1 else 0) = permutations g n := by
  have zeroMass (b' g' n' : Nat) : drawMass b' g' n' (fun _ => 0) = 0 := by
    induction n' generalizing b' g' with
    | zero => rfl
    | succ n ih => simp [drawMass, ih]
  induction n generalizing b g with
  | zero => rfl
  | succ n ih =>
    have impossible : (fun x : Nat => if x+1 ≤ 0 then (1 : Nat) else 0) = fun _ => 0 := by
      funext x
      simp
    simp only [drawMass, permutations, impossible, zeroMass, ih, Nat.mul_zero, Nat.add_zero]

/-- Disagreement between a blinded reference and the measured label
understates truth discrepancies by at most the reference's own mistakes. -/
theorem audit_reference_bridge (rows : List (Bool × Bool × Bool)) :
    rows.countP (fun (v,t,_) => v != t) ≤
    rows.countP (fun (v,_,s) => v != s) + rows.countP (fun (_,t,s) => t != s) := by
  induction rows with
  | nil => decide
  | cons row xs ih =>
    rcases row with ⟨v,t,s⟩
    cases v <;> cases t <;> cases s <;> simp_all <;> omega

/-- One audit can be answered in either zero-payoff world simply by
orienting the archive hits as the type of this hit (or opposite of this miss).
All three arms have both kinds of factual observations. -/
theorem audit_short_cold (bit truth : Bool) :
    ∃ orientation : Bool, (if bit then orientation else !orientation) = truth ∧
      let ch : Channel := fun _ => if orientation then ⟨1,0⟩ else ⟨0,1⟩
      let law : NoisyLaw := ⟨1,ch,ch,1,fun _ => true⟩
      0 < (threeMissMass law).total ∧ noisyValue law noBlock 2 (threeMissMass law) 9 = 0 := by
  cases bit <;> cases truth <;> first | exact ⟨true, by decide⟩ | exact ⟨false, by decide⟩

/-- When the direct laws establish posterior G and zero future direct reward,
a single trusted G hit on fork gives a positive floor with ten factual misses. -/
theorem audit_short_pivot (h m : Nat) (hit : 1 ≤ h) (misses : m ≤ 10) :
    rateLE 1 10 h m ∧ 2+18+1+4+8 ≤ 34 ∧ 2+18+1+2*4+8 > 34 ∧
      noisyPrice .later+noisyPrice .fork > 9 ∧ noisyPrice .keep+noisyPrice .fork > 9 := by
  exact ⟨rate_sandwich hit misses, by decide, by decide, by decide, by decide⟩

/-- Each of these arm/type tables contains all four truth/bit cells, so
the position of any one specified trusted label can be accommodated by
permutation. Even with a free suffix oracle the panel loses to deferral. -/
theorem audit_long_one_root :
    let d := 199*7100*3000*100000
    let kg := 10*(d/199)
    let fg := 189*(d/7100)
    let kb := d/100000
    let fb := d/3000
    19900000*kg=1000000*d ∧ 7100*fg=189*d ∧ 100000*kb=d ∧ 3000*fb=d ∧
    fg ≤ kg ∧ kb ≤ fb ∧
    (91*kg+25*fg+19*(50*kb+66*fb))*20000000 < 116*1000001*d := by decide

/-- x hit roots and y miss roots in the unresolved blocks are truly G.
The independent type margin links previously separate agreement strata. -/
theorem audit_margin_transport (x y : Nat) (margin : 70+10+x+y = 100) :
    20-x = y ∧ partialForkFrame.counts x y true = (90-y,10+y) ∧
      partialForkFrame.counts x y false = (100+y,9900-y) := by
  simp [partialForkFrame,PartialArm.counts]
  omega

/-- The warm paired fork frame has E misplaced types in each of its two
agreement strata of 20. Both strata measure the same error total because
the independent G margin is fixed. -/
def auditForkValue (audits E : Nat) : Nat :=
  let d := weakD
  let scale := d^75
  let cash := 950-1-2-575-4*audits
  let forks := min 41 (cash/9)
  let rem := cash-9*forks
  let keeps := if forks < 41 ∧ 5 ≤ rem then 1 else 0
  let defers := if forks < 41 ∧ rem = 4 then 1 else 0
  let high := fun p => p^25+25*(d-p)*p^24
  let score := fun f k l =>
    let wf := high f*high (d-k)*high (d-l)
    let wl := high l*high (d-k)*high (d-f)
    25*(f+k+l)*scale + wf*(forks*f+keeps*k+defers*l) +
      wl*(41*l) + (scale-wf-wl)*(41*k)
  score (9000000-100000*E) 500000 500001 + 19*score (100000+1000*E) 500001 500000

def auditDeferValue := 116*(500001+19*500000)*weakD^75
def auditBeatsDefer (n e : Nat) : Bool := decide (auditForkValue n e > auditDeferValue)

theorem audit_fixed_minima :
    ((List.range 21).all (fun e => decide (e < 12 ∨
      20*auditTail 20 e 3 0 ≤ permutations 20 3))) = true ∧
    20*auditTail 20 11 3 0 > permutations 20 3 ∧
    20*auditTail 20 13 2 0 > permutations 20 2 ∧
    20*auditTail 20 13 1 0 > permutations 20 1 ∧
    20*auditTail 20 13 0 0 > permutations 20 0 ∧
    20*auditTail 20 13 4 1 > permutations 20 4 ∧
    ((List.range 21).all (fun e => decide (e < 13 ∨
      20*auditTail 20 e 5 1 ≤ permutations 20 5))) = true := by decide

/-- Stop at three clean draws, or continue from exactly one error at three
to five and require two clean draws. Both events use the same permutation.
Extend early stops by all possible ordered pairs when counting risk. -/
def auditEarlyMass (e : Nat) :=
  let g := 20-e
  permutations g 3 * permutations 17 2 + 3*e*permutations g 2*permutations (g-2) 2

theorem audit_two_looks :
    ((List.range 21).all (fun e => decide (e < 13 ∨
      auditEarlyMass e ≤ auditEarlyMass 13))) = true ∧
    15504*auditEarlyMass 13 = 749*permutations 20 5 ∧ 20*749 < 15504 := by decide

/-- At these two identical 20-root strata a clean sample is more revealing
when concentrated in either one. Conditional on E the two permutations are
independent; the worst case places the same E errors in each stratum. -/
theorem audit_split_priority :
    ((List.range 10).all (fun n => (List.range (n+1)).all (fun k =>
      (List.range 21).all (fun e => decide (
        permutations (20-e) n * permutations 20 k * permutations 20 (n-k) ≤
        permutations 20 n * permutations (20-e) k * permutations (20-e) (n-k)))))) = true := by decide

set_option maxRecDepth 8192 in
set_option maxHeartbeats 4000000 in
theorem audit_purchase_frontier :
    (([3,5] : List Nat).all (fun n => (List.range 21).all (fun e =>
      auditBeatsDefer n e == decide (e ≤ 12)))) = true ∧
    ((List.range 3).all (fun n => !(auditBeatsDefer n 13))) = true ∧
    ((List.range 9).all (fun n => !(auditBeatsDefer n (20-n)))) = true ∧
    ((List.range 12).all (fun e => auditBeatsDefer 9 e)) = true := by decide

/-- A single global budget bounds every routed history, including a pre-paid
pair, a newly screened pair and paths that deplete the whole deployment. -/
theorem routed_capacity (reads setup : Nat) :
    (2+18+1+4*reads+setup+8 ≤ 34 → reads ≤ 1) ∧
    (2+18+1+6*reads+setup+8 ≤ 34 → reads = 0) ∧
    (2+1+4*reads+setup+575 ≤ 950 → reads ≤ 93) ∧
    (2+1+6*reads+setup+575 ≤ 950 → reads ≤ 62) := by omega

theorem routed_short_loss :
    let ch : Channel := fun | .keep => ⟨6,5⟩ | .later => ⟨4,5⟩ | .fork => ⟨6,4⟩
    let law : NoisyLaw := ⟨10,ch,ch,1,fun _ => true⟩
    ([8,9,13] : List Nat).all (fun cash => decide (forcedFirst law .fork cash < policyScore law noBlock 2
      (.ignore .later (.ignore .later .stop)) (threeMissMass law) cash)) = true := by decide

/-- Exact count projection for distinct, checked roots of one closed
arm/bit frame. The remaining named slots can take any permutation. -/
theorem routed_exact_cell (answers : List Bool) (g b : Nat) :
    (∃ rest : List Bool, (answers++rest).count true = g ∧ (answers++rest).count false = b) ↔
      answers.count true ≤ g ∧ answers.count false ≤ b := by
  constructor
  · rintro ⟨rest,hg,hb⟩
    simp only [List.count_append] at hg hb
    omega
  · rintro ⟨hg,hb⟩
    refine ⟨List.replicate (g-answers.count true) true ++
      List.replicate (b-answers.count false) false, ?_⟩
    simp [List.count_append,List.count_replicate] <;> omega

/-- An adaptive route sees only a prefix. Enough inventory of each type
can realize every possible reply on that prefix. -/
theorem routed_fill (answers : List Bool) (g b : Nat)
    (hg : answers.length ≤ g) (hb : answers.length ≤ b) :
    ∃ rest : List Bool, (answers++rest).count true = g ∧ (answers++rest).count false = b := by
  have cg := List.count_le_length (a := true) (l := answers)
  have cb := List.count_le_length (a := false) (l := answers)
  exact (routed_exact_cell answers g b).mpr ⟨by omega, by omega⟩

def coldCell (fork hit good : Bool) : Nat :=
  if fork then (if hit then 95 else 4955)
  else if good then (if hit then 500001 else 9499999)
  else (if hit then 500000 else 9500000)

theorem routed_adverse_completion (fork hit : Bool) (answers : List Bool) (n : answers.length ≤ 95) :
    ∃ rest : List Bool, (answers++rest).count true = coldCell fork hit true ∧
      (answers++rest).count false = coldCell fork hit false := by
  apply routed_fill <;> cases fork <;> cases hit <;> simp [coldCell] <;> omega

/-- Same direct laws across types for keep and defer in this witness.
Even a free oracle for the 41 later offers loses the 25 mandatory fork slots. -/
theorem routed_campaign_loss :
    let d := 10000000*5050
    let defer := (500001+19*500000)*5050
    let fork := 20*95*10000000
    95+95 = 190 ∧ 4955+4955 = 9910 ∧ 500001+500000 = 1000001 ∧
    9499999+9500000 = 18999999 ∧ 95*10000000 < 500000*5050 ∧
    1000000*(91*defer+25*fork) < 5020298*(20*d) ∧
    100000000*116*defer = 580000058*(20*d) ∧
    1000000*(25*defer) > 1000000*(25*fork)+779703*(20*d) := by decide

/-- Two archives that share the entire fork truth and all keep truth.
Move the single B defer root from a miss to a hit, changing only two
hidden labels. The 25/arm prefix suffices in one; even 41 free certain
successes cannot rescue the purchase in the other. -/
theorem routed_opposite_worlds :
    let d := 10000000*19999999
    let k := (500000+19*500001)*19999999
    let f := (9000000+19*100000)*19999999
    let lo := 1000001*10000000
    let hi := 1000000*10000000+19*d
    116*lo < 25*(lo+k+f) ∧ 25*(hi+k+f)+41*20*d < 116*hi := by decide

/-- Couple an adaptive observer up to the first exceptional defer root.
On the common no-exception path let h,m be the number of distinct inspected
hits/misses. Of H*M choices of the hidden positions at most h*M+m*H can
change that path. -/
theorem routed_rare_positions (h m budget H M : Nat) (size : H ≤ M) (funded : h+m ≤ budget) :
    h*M+m*H ≤ budget*M := by
  calc
    _ ≤ h*M+m*M := Nat.add_le_add_left (Nat.mul_le_mul_left _ size) _
    _ = (h+m)*M := (Nat.add_mul ..).symm
    _ ≤ _ := Nat.mul_le_mul_right _ funded

/-- For two unit-cost screens in a conjunctive audit the cheaper order
in expectation depends on which screen is more likely to fail first. -/
theorem routed_first_cost (d a b feeA feeB : Nat) (ha : a ≤ d) (hb : b ≤ d) :
    d*feeA + a*feeB ≤ d*feeB + b*feeA ↔ (d-b)*feeA ≤ (d-a)*feeB := by
  rw [Nat.sub_mul,Nat.sub_mul]
  have := Nat.mul_le_mul_right feeA hb
  have := Nat.mul_le_mul_right feeB ha
  omega

/-- The probability of a clean without-replacement prefix is at most
the with-replacement product. The falling factorial also handles a
too-small clean subpopulation. No independence of the reviewers is used. -/
theorem routed_clean_bound (N G a d n : Nat) (support : G ≤ N) (fraction : G*d ≤ N*a)
    (valid : a ≤ d) : permutations G n * d^n ≤ permutations N n * a^n := by
  induction n generalizing N G with
  | zero => simp [permutations]
  | succ n ih =>
    by_cases z : G=0
    · simp [z,permutations]
    have pos : 0 < N := by omega
    have next : (G-1)*d ≤ (N-1)*a := by
      rw [Nat.sub_mul, Nat.sub_mul]
      simp only [Nat.one_mul]
      omega
    have h := Nat.mul_le_mul fraction (ih (N-1) (G-1) (by omega) next)
    simpa only [permutations,Nat.pow_succ,Nat.mul_assoc,Nat.mul_left_comm,Nat.mul_comm] using h

/-- Reaching every quorum entails passing any specific false premise's
screen, even when switching order or stopping on an earlier discrepancy. -/
theorem routed_joint_risk (ws : List W) (w : W → Nat) (grant badPass : W → Bool)
    (requiresPass : ∀ s, grant s = true → badPass s = true)
    (risk : 20 * mass ws w badPass ≤ (ws.map w).sum) :
    20 * mass ws w grant ≤ (ws.map w).sum := by
  have sub (xs : List W) : mass xs w grant ≤ mass xs w badPass := by
    induction xs with
    | nil => simp [mass]
    | cons s xs ih =>
      cases h : grant s with
      | true => simpa only [mass,List.map_cons,List.sum_cons,h,requiresPass s h,ite_true]
                  using Nat.add_le_add_left ih (w s)
      | false => cases hb : badPass s <;> simp [mass,h,hb] at * <;> omega
  exact Nat.le_trans (Nat.mul_le_mul_left _ (sub ws)) risk

/-- Per-frame all-match risk limits at the four frozen quotas. -/
theorem routed_screen_risks :
    20*65^7 ≤ 100^7 ∧ 20*60^6 ≤ 100^6 ∧ 20*73^10 ≤ 100^10 ∧
    20*88^25 ≤ 100^25 := by decide

theorem routed_screen_rates (kh km dh dm : Nat)
    (khit : 73*1000001 ≤ 100*kh) (kmiss : 100*km ≤ 12*18999999)
    (dhit : 100*dh ≤ 35*1000001) (dmiss : 60*18999999 ≤ 100*dm) :
    24*(kh+km) ≤ 100*kh ∧ 100*dh ≤ 3*(dh+dm) ∧ 0 < kh+km ∧ 0 < dh+dm := by omega

/-- The checked keep-low tail at a 24% B success floor is under 2%.
On the other bands the first 13 funded visits all keep. The 25 defer
prefix offers cancel against the same 25 under always-defer. -/
theorem routed_screen_margin :
    100*nearHits 100 76 25 < 2*100^25 ∧
    950-2-1-48*6-575 = 84 ∧ 84-12*6 ≥ 9 ∧
    (25*100+13*98)*19*24 > 91*(100+19*3)*100 ∧
    (25*100+13*98)*19*24-91*(100+19*3)*100 = 292244 ∧
    2+1+48*6+116*5 ≤ 950 := by decide

/-- One shared type across the 116 offers. Allow the direct competitor to
know that type for free before choosing each action. All rates share scale d. -/
theorem joint_oracle_null (d fg fb kg kb lg lb : Nat) (kgOK : kg ≤ d) (lgOK : lg ≤ d)
    (small : 25*(fg+19*fb+kg+19*kb+lg+19*lb) ≤
      116*(max kg lg+19*max kb lb)+10*d) :
    475*fb ≤ 101*d+1729*max kb lb := by
  have hg : max kg lg ≤ kg+lg := by omega
  have hb : max kb lb ≤ kb+lb := by omega
  have hm : max kg lg ≤ d := by omega
  omega

private def jointPeak (f : Nat → Nat) : Nat → Nat
  | 0 => f 0
  | n+1 => max (jointPeak f n) (f (n+1))

private theorem jointPeak_ge (f : Nat → Nat) {i n : Nat} (h : i ≤ n) : f i ≤ jointPeak f n := by
  induction n with
  | zero =>
    obtain rfl : i = 0 := by omega
    exact Nat.le_refl _
  | succ n ih =>
    by_cases hn : i ≤ n
    · exact Nat.le_trans (ih hn) (Nat.le_max_left _ _)
    · obtain rfl : i = n+1 := by omega
      exact Nat.le_max_right _ _

private def forkPeak (hi : Nat) := jointPeak (fun x => x^4*(9910-x*(1000-hi)/hi)^48) 190
private def forkDen := 190^4*9910^48
private def rateFloor (lo : Nat) := 475*lo-101000
private def directC (t : Nat) := 100*18999999*t
private def directPeak (t : Nat) := if t=0 then 1 else jointPeak (fun i =>
  (100-i)^2 * (min (directC t) ((i+1)*1000001*(1729000-t)))^2) 99
private def directDen (t : Nat) := if t=0 then 1 else 100^2*(directC t)^2
private def riskRows : List (Nat × Nat) :=
  [(0,240),(240,259),(259,278),(278,303),(303,353),(353,533),(533,1000)]

theorem joint_cover (n d : Nat) (h : n ≤ d) : ∃ p ∈ riskRows,
    p.1*d ≤ 1000*n ∧ 1000*n ≤ p.2*d := by
  by_cases h1 : 1000*n ≤ 240*d
  · exact ⟨(0,240), by decide, by simp, h1⟩
  by_cases h2 : 1000*n ≤ 259*d
  · exact ⟨(240,259), by decide, by omega, h2⟩
  by_cases h3 : 1000*n ≤ 278*d
  · exact ⟨(259,278), by decide, by omega, h3⟩
  by_cases h4 : 1000*n ≤ 303*d
  · exact ⟨(278,303), by decide, by omega, h4⟩
  by_cases h5 : 1000*n ≤ 353*d
  · exact ⟨(303,353), by decide, by omega, h5⟩
  by_cases h6 : 1000*n ≤ 533*d
  · exact ⟨(353,533), by decide, by omega, h6⟩
  exact ⟨(533,1000), by decide, by omega, by dsimp; omega⟩

theorem joint_rate_floor (lo fb db d : Nat) (hlo : lo*d ≤ 1000*fb)
    (null : 475*fb ≤ 101*d+1729*db) : (rateFloor lo)*d ≤ 1729000*db := by
  unfold rateFloor
  rw [Nat.sub_mul, Nat.mul_assoc]
  omega

theorem joint_fork_cell (x y hi : Nat) (hx : x ≤ 190) (hy : x*(1000-hi) ≤ hi*y) :
    x^4*(9910-y)^48 ≤ forkPeak hi := by
  have hd : x*(1000-hi)/hi ≤ y := Nat.div_le_of_le_mul (by simpa [Nat.mul_comm] using hy)
  exact Nat.le_trans (Nat.mul_le_mul_left _ (Nat.pow_le_pow_left (by omega : 9910-y ≤ 9910-x*(1000-hi)/hi) 48))
    (jointPeak_ge (fun x => x^4*(9910-x*(1000-hi)/hi)^48) hx)

private theorem joint_two_squares {a b c d u v p q : Nat}
    (h : a*b ≤ c*d) (j : u*v ≤ p*q) :
    (b^2*v^2)*(a^2*u^2) ≤ (c^2*p^2)*(d^2*q^2) := by
  simpa only [Nat.mul_pow,Nat.mul_comm,Nat.mul_assoc,Nat.mul_left_comm] using
    Nat.mul_le_mul (Nat.pow_le_pow_left h 2) (Nat.pow_le_pow_left j 2)

theorem joint_direct_cell (z m t : Nat) (hz : z ≤ 1000001) (hm : m ≤ 18999999)
    (share : m*t ≤ z*(1729000-t)) :
    ((1000001-z)^2*m^2)*directDen t ≤ directPeak t*(1000001^2*18999999^2) := by
  by_cases ht : t=0
  · simp only [ht,directDen,directPeak,ite_true,Nat.mul_one,Nat.one_mul]
    exact Nat.mul_le_mul (Nat.pow_le_pow_left (Nat.sub_le _ _) 2) (Nat.pow_le_pow_left hm 2)
  let i := min 99 (100*z/1000001)
  have il : i*1000001 ≤ 100*z := by dsimp [i]; omega
  have ir : 100*z ≤ (i+1)*1000001 := by dsimp [i]; omega
  have im : i ≤ 99 := Nat.min_le_left _ _
  have hit : 100*(1000001-z) ≤ (100-i)*1000001 := by omega
  have upper : 100*(m*t) ≤ (i+1)*1000001*(1729000-t) := by
    calc
      _ ≤ 100*(z*(1729000-t)) := Nat.mul_le_mul_left _ share
      _ = (100*z)*(1729000-t) := by ac_rfl
      _ ≤ _ := Nat.mul_le_mul_right _ ir
  have miss : directC t*m ≤ min (directC t) ((i+1)*1000001*(1729000-t))*18999999 := by
    by_cases h : directC t ≤ (i+1)*1000001*(1729000-t)
    · rw [Nat.min_eq_left h]
      exact Nat.mul_le_mul_left _ hm
    · rw [Nat.min_eq_right (by omega)]
      simpa only [directC,Nat.mul_assoc,Nat.mul_comm,Nat.mul_left_comm] using
        Nat.mul_le_mul_right 18999999 upper
  have a := joint_two_squares hit miss
  simp only [directDen,directPeak,ht,ite_false]
  exact Nat.le_trans a (Nat.mul_le_mul_right _ (jointPeak_ge (fun i => (100-i)^2*(min (directC t) ((i+1)*1000001*(1729000-t)))^2) im))

set_option maxRecDepth 4000 in
set_option maxHeartbeats 4000000 in
theorem joint_risk_table : riskRows.all (fun p =>
    decide (20*forkPeak p.2*directPeak (rateFloor p.1) ≤ forkDen*directDen (rateFloor p.1))) = true := by decide

/-- Combine the fork and the B-best direct arm in the same hidden law.
The other direct arm's required matches can only reduce the grant mass. -/
theorem joint_product_cap {lo hi x y z m : Nat} (row : (lo,hi) ∈ riskRows)
    (hx : x ≤ 190) (hy : x*(1000-hi) ≤ hi*y) (hz : z ≤ 1000001) (hm : m ≤ 18999999)
    (share : m*rateFloor lo ≤ z*(1729000-rateFloor lo)) :
    20*(x^4*(9910-y)^48)*((1000001-z)^2*m^2) ≤ forkDen*(1000001^2*18999999^2) := by
  have box := of_decide_eq_true ((List.all_eq_true.mp joint_risk_table) _ row)
  have dc : 0 < directDen (rateFloor lo) := by
    unfold directDen directC
    split
    · decide
    · rename_i h; exact Nat.mul_pos (by decide) (Nat.pow_pos (Nat.mul_pos (by decide : 0 < 100*18999999) (by omega)))
  apply Nat.le_of_mul_le_mul_right (c := directDen (rateFloor lo)) _ dc
  calc
    _ = 20*(x^4*(9910-y)^48)*(((1000001-z)^2*m^2)*directDen (rateFloor lo)) := by simp only [Nat.mul_assoc,Nat.mul_left_comm,Nat.mul_comm]
    _ ≤ (20*forkPeak hi)*(directPeak (rateFloor lo)*(1000001^2*18999999^2)) :=
      Nat.mul_le_mul (Nat.mul_le_mul_left _ (joint_fork_cell _ _ _ hx hy)) (joint_direct_cell _ _ _ hz hm share)
    _ = (20*forkPeak hi*directPeak (rateFloor lo))*(1000001^2*18999999^2) := by simp only [Nat.mul_assoc,Nat.mul_left_comm,Nat.mul_comm]
    _ ≤ (forkDen*directDen (rateFloor lo))*(1000001^2*18999999^2) := Nat.mul_le_mul_right _ box
    _ = _ := by simp only [Nat.mul_assoc,Nat.mul_left_comm,Nat.mul_comm]

/-- Averaging over the next live receipt cannot beat the type-aware direct
cap. Apply this step at each history, with both children bounded at n. -/
theorem joint_direct_step (p den best n childUnit yes no : Nat)
    (a : p ≤ best) (b : p ≤ den) (h : yes ≤ n*best*childUnit) (m : no ≤ n*best*childUnit) :
    p*(den*childUnit)+p*yes+(den-p)*no ≤ (n+1)*best*(den*childUnit) := by
  calc
    _ ≤ best*(den*childUnit)+p*(n*best*childUnit)+(den-p)*(n*best*childUnit) :=
      Nat.add_le_add (Nat.add_le_add (Nat.mul_le_mul_right _ a) (Nat.mul_le_mul_left _ h)) (Nat.mul_le_mul_left _ m)
    _ = best*(den*childUnit)+(p+(den-p))*(n*best*childUnit) := by rw [Nat.add_mul]; omega
    _ = _ := by
      rw [show p+(den-p)=den by omega, Nat.add_mul, Nat.add_mul, Nat.one_mul]
      ac_rfl

private theorem jointRatioMul {a b c d e f g h : Nat}
    (x : a*d ≤ b*c) (y : e*h ≤ f*g) : (a*e)*(d*h) ≤ (b*f)*(c*g) := by
  simpa only [Nat.mul_assoc,Nat.mul_left_comm,Nat.mul_comm] using Nat.mul_le_mul x y

private theorem joint_perm (k n s : Nat) (h : k ≤ n) :
    permutations k s*n^s ≤ permutations n s*k^s :=
  routed_clean_bound n k k n s h (by simp only [Nat.mul_comm, Nat.le_refl]) h

/-- Finite-population probability with four independent permutations.
x,y and z,m count B in fork and in the B-best direct arm's hit/miss
frames respectively. A pass on all six requires these four matches. -/
theorem joint_false_grant (x y z m : Nat) (hx : x ≤ 190) (hy : y ≤ 9910)
    (hz : z ≤ 1000001) (hm : m ≤ 18999999)
    (null : 475*x*(z+m) ≤ 101*(x+y)*(z+m)+1729*z*(x+y)) :
    20*((permutations x 4*permutations (9910-y) 48)*
        (permutations (1000001-z) 2*permutations m 2)) ≤
      (permutations 190 4*permutations 9910 48)*(permutations 1000001 2*permutations 18999999 2) := by
  by_cases empty : x+y=0
  · have : x=0 := by omega
    simp [this,permutations]
  obtain ⟨⟨lo,hi⟩,row,lower,upper⟩ := joint_cover x (x+y) (by omega)
  change lo*(x+y) ≤ 1000*x at lower
  change 1000*x ≤ hi*(x+y) at upper
  have fh : x*(1000-hi) ≤ hi*y := by
    rw [Nat.mul_sub,Nat.mul_comm x 1000,Nat.mul_comm x hi]
    rw [Nat.mul_add] at upper
    omega
  have tBound : rateFloor lo ≤ 1729000 := by
    have lim : ∀ p ∈ riskRows, p.1 ≤ 1000 := by decide
    have := lim _ row
    change lo ≤ 1000 at this
    unfold rateFloor
    omega
  have hl : lo*((x+y)*(z+m)) ≤ 1000*(x*(z+m)) := by
    simpa only [Nat.mul_assoc] using Nat.mul_le_mul_right (z+m) lower
  have rate := joint_rate_floor lo (x*(z+m)) (z*(x+y)) ((x+y)*(z+m)) hl
    (by simpa only [Nat.mul_assoc] using null)
  have scaled : ((z+m)*rateFloor lo)*(x+y) ≤ (z*1729000)*(x+y) := by
    simpa only [Nat.mul_assoc,Nat.mul_comm,Nat.mul_left_comm] using rate
  have direct := Nat.le_of_mul_le_mul_right scaled (by omega : 0 < x+y)
  have share : m*rateFloor lo ≤ z*(1729000-rateFloor lo) := by
    rw [Nat.mul_sub]; rw [Nat.add_mul] at direct; omega
  have peak := joint_product_cap row hx fh hz hm share
  have fork := jointRatioMul (joint_perm x 190 4 hx) (joint_perm (9910-y) 9910 48 (Nat.sub_le _ _))
  have arm := jointRatioMul (joint_perm (1000001-z) 1000001 2 (Nat.sub_le _ _)) (joint_perm m 18999999 2 hm)
  have frac := jointRatioMul fork arm
  let denom := forkDen*(1000001^2*18999999^2)
  have pos : 0 < denom := by decide
  apply Nat.le_of_mul_le_mul_right (c := denom) _ pos
  calc
    _ = 20*(((permutations x 4*permutations (9910-y) 48)*
        (permutations (1000001-z) 2*permutations m 2))*denom) := by rw [Nat.mul_assoc]
    _ ≤ _ := Nat.mul_le_mul_left 20 frac
    _ = ((permutations 190 4*permutations 9910 48)*(permutations 1000001 2*permutations 18999999 2))*
      (20*(x^4*(9910-y)^48)*((1000001-z)^2*m^2)) := by simp only [Nat.mul_assoc,Nat.mul_left_comm,Nat.mul_comm]
    _ ≤ _ := Nat.mul_le_mul_left _ peak

/-- In a family where only fork misses can reject, delaying all twelve
certain matches until after that screen saves exactly their cost on failure. -/
theorem joint_first_frame (prefixWork pass fail : Nat) :
    prefixWork+72*(pass+fail) = (prefixWork+72*pass)+72*fail := by
  rw [Nat.mul_add, Nat.add_assoc]

theorem joint_ledger :
    2+1+60*6+575+12 = 950 ∧ 2+1+60*6+116*5+7 = 950 ∧
    2+1+48*6+60*6+575 > 950 ∧ 34-2-18-1-6 < 8 ∧
    25*(20+19+1)+20*(84/4) < 116*19 := by decide

/-- On failure fall back to the fully funded direct service. In a two-world
mixture commission only for a strict advantage after weighting both paths. -/
theorem joint_commission (direct losing win loss pass fail good bad : Nat)
    (gap : losing+loss = direct) :
    (good+bad)*(pass+fail)*direct <
      good*(pass+fail)*(direct+win)+bad*(pass*losing+fail*direct) ↔
    bad*pass*loss < good*(pass+fail)*win := by
  subst direct
  simp only [Nat.add_mul,Nat.mul_add,Nat.mul_assoc]
  omega

/-- Each permutation of the three assigned policies has probability 1/6.
For either fixed comparator each ordered pair of distinct roots occurs once. -/
def commissionFactor (audit direct : Nat) := 116+audit-direct

theorem commission_randomized_pair (a b c x y z : Nat) (hx : x ≤ 116) (hy : y ≤ 116)
    (hz : z ≤ 116) :
    commissionFactor a y + commissionFactor a z + commissionFactor b x +
    commissionFactor b z + commissionFactor c x + commissionFactor c y + 2*(x+y+z)
      = 6*116+2*(a+b+c) := by unfold commissionFactor; omega

/-- A latent triple before random assignment. Direct is either one fixed
registered comparator. Equal-weight duplicates can encode rational weights. -/
structure CommissionBlock where
  a : Nat
  b : Nat
  c : Nat
  x : Nat
  y : Nat
  z : Nat

private def CommissionBlock.auditSum (r : CommissionBlock) := r.a+r.b+r.c
private def CommissionBlock.directSum (r : CommissionBlock) := r.x+r.y+r.z
private def CommissionBlock.factorSum (r : CommissionBlock) :=
  commissionFactor r.a r.y + commissionFactor r.a r.z + commissionFactor r.b r.x +
  commissionFactor r.b r.z + commissionFactor r.c r.x + commissionFactor r.c r.y

/-- The null is about the conditional *population mean*. An individual
triple may favor commissioning. Averaging over all six assignments of
each triple gives exactly the one-step inequality used at a history node. -/
theorem commission_transport (rs : List CommissionBlock) (scale gain : Nat)
    (valid : ∀ r ∈ rs, r.x ≤ 116 ∧ r.y ≤ 116 ∧ r.z ≤ 116)
    (null : scale*(rs.map CommissionBlock.auditSum).sum ≤
      scale*(rs.map CommissionBlock.directSum).sum + 3*rs.length*gain) :
    scale*(rs.map CommissionBlock.factorSum).sum ≤ (116*scale+gain)*(6*rs.length) := by
  have balance (xs : List CommissionBlock) (ok : ∀ r ∈ xs, r.x ≤ 116 ∧ r.y ≤ 116 ∧ r.z ≤ 116) :
      (xs.map CommissionBlock.factorSum).sum + 2*(xs.map CommissionBlock.directSum).sum =
        696*xs.length + 2*(xs.map CommissionBlock.auditSum).sum := by
    induction xs with
    | nil => simp
    | cons r xs ih =>
      obtain ⟨hx,hy,hz⟩ := ok r (by simp)
      have row := commission_randomized_pair r.a r.b r.c r.x r.y r.z hx hy hz
      change r.factorSum+2*r.directSum = 696+2*r.auditSum at row
      have tail := ih (fun v h => ok v (by simp [h]))
      simp only [List.map_cons,List.sum_cons,List.length_cons]
      omega
  let sums := (rs.map CommissionBlock.auditSum).sum
  let direct := (rs.map CommissionBlock.directSum).sum
  have h := congrArg (scale*·) (balance rs valid)
  change scale*(_+2*direct) = scale*(696*rs.length+2*sums) at h
  simp only [Nat.mul_add] at h
  rw [show scale*(2*direct)=2*(scale*direct) by ac_rfl,
      show scale*(2*sums)=2*(scale*sums) by ac_rfl,
      show scale*(696*rs.length)=696*(scale*rs.length) by ac_rfl] at h
  change scale*sums ≤ scale*direct+3*rs.length*gain at null
  rw [show 3*rs.length*gain=3*(gain*rs.length) by ac_rfl] at null
  rw [Nat.add_mul, show 116*scale*(6*rs.length)=696*(scale*rs.length) by
        change 116*scale*(6*rs.length)=(116*6)*(scale*rs.length); ac_rfl,
      show gain*(6*rs.length)=6*(gain*rs.length) by ac_rfl]
  omega


theorem commission_missing (lo a b hi : Nat) (hl : lo ≤ a) (hh : b ≤ hi) :
    commissionFactor lo hi ≤ commissionFactor a b := by unfold commissionFactor; omega

private theorem commission_sum_le (xs : List Nat) (f g : Nat → Nat) (h : ∀ i, f i ≤ g i) :
    (xs.map f).sum ≤ (xs.map g).sum := by
  induction xs with
  | nil => simp
  | cons x xs ih => exact Nat.add_le_add (h x) ih

private theorem commission_scale (xs : List Nat) (f : Nat → Nat) (k : Nat) :
    (xs.map (fun i => k*f i)).sum = k*(xs.map f).sum := by
  induction xs with
  | nil => simp
  | cons x xs ih => simp [Nat.mul_add,ih]

/-- Count complete equally weighted paths which cross at any prefix.
The observation law at a node can depend on the entire previous history. -/
def commissionCross (atoms : List Nat) (factor : List Nat → Nat → Nat) (base limit : Nat) :
    Nat → List Nat → Nat → Nat → Nat
  | 0, _, c, d => if limit*d ≤ c then 1 else 0
  | n+1, h, c, d => if limit*d ≤ c then atoms.length^(n+1) else
      (atoms.map (fun i => commissionCross atoms factor base limit n (i::h) (c*factor h i) (d*base))).sum

theorem commission_stopping (atoms : List Nat) (factor : List Nat → Nat → Nat) (base limit : Nat)
    (positive : 0 < base) (null : ∀ h, (atoms.map (factor h)).sum ≤ atoms.length*base)
    (n : Nat) (h : List Nat) (c d : Nat) :
    limit*d*commissionCross atoms factor base limit n h c d ≤ c*atoms.length^n := by
  induction n generalizing h c d with
  | zero =>
    simp only [commissionCross,Nat.pow_zero,Nat.mul_one]
    split <;> simp_all
  | succ n ih =>
    rw [commissionCross]
    split
    · rename_i crossed; exact Nat.mul_le_mul_right _ crossed
    · let count := fun i => commissionCross atoms factor base limit n (i::h) (c*factor h i) (d*base)
      have child (i : Nat) : (limit*(d*base))*count i ≤ (c*atoms.length^n)*factor h i := by
        simpa only [count,Nat.mul_assoc,Nat.mul_comm,Nat.mul_left_comm] using ih (i::h) (c*factor h i) (d*base)
      have total := commission_sum_le atoms _ _ child
      rw [commission_scale,commission_scale] at total
      apply Nat.le_of_mul_le_mul_right (c := base) _ positive
      calc
        _ = (limit*(d*base))*(atoms.map count).sum := by simp only [count,Nat.mul_assoc,Nat.mul_comm,Nat.mul_left_comm]
        _ ≤ _ := total
        _ ≤ (c*atoms.length^n)*(atoms.length*base) := Nat.mul_le_mul_left _ (null h)
        _ = _ := by simp only [Nat.pow_succ,Nat.mul_assoc]

/-- This comparator is fixed in the law, even if the Governor never knows
which direct policy has the greater mean. Both must cross at the same look. -/
theorem commission_false_launch (atoms : List Nat) (factor : List Nat → Nat → Nat) (base n launches : Nat)
    (positive : 0 < base) (null : ∀ h, (atoms.map (factor h)).sum ≤ atoms.length*base)
    (both : launches ≤ commissionCross atoms factor base 20 n [] 1 1) :
    20*launches ≤ atoms.length^n := by
  have h := commission_stopping atoms factor base 20 positive null n [] 1 1
  exact Nat.le_trans (Nat.mul_le_mul_left _ both) (by simpa using h)

/-- Identical chosen scores for deterministic assignment to three roots.
Unseen entries can reverse the ex ante ranking of the three policies. -/
theorem commission_selection_witness :
    (25+25+25 > max (5+5+5) (6+6+6)) ∧
    (25+0+0 < min (100+5+100) (100+100+6)) := by decide

theorem commission_paid_looks :
    136^18 < 20*116^18 ∧ 20*116^19 ≤ 136^19 ∧
    135^19 < 20*116^19 ∧ 20*116^20 ≤ 135^20 ∧
    20*(116000+220)^20 ≤ 135000^20 ∧ 135000^20 < 20*(116000+221)^20 ∧
    25*135^29 < 20*116^30 ∧ 20*116^31 ≤ 25*135^30 ∧
    2^4 < 20 ∧ 20 ≤ 2^5 := by decide

theorem commission_budget (blocks : Nat) :
    2+1+3+60*6+575+9 = 950 ∧ 2+1+3+60*6+116*5+4 = 950 ∧
    (2+1+3+3*blocks+60*6+116*5 ≤ 950 ↔ blocks ≤ 1) ∧
    3*20*3 = 180 ∧ 34-2-18-1-3-6 < 8 := by omega

/-- In one observed 25/5/6 block, only one of each comparator's three
potential outcomes was observed. The interval endpoints are feasible by
filling both missing campaign scores with 0 or 116. -/
theorem commission_acquisition_loss (unseen₁ unseen₂ : Nat)
    (a : unseen₁ ≤ 116) (b : unseen₂ ≤ 116) :
    (5+unseen₁+unseen₂ ≤ 36+201 ∧ 36 ≤ 5+unseen₁+unseen₂+31) ∧
    (6+unseen₁+unseen₂ ≤ 36+202 ∧ 36 ≤ 6+unseen₁+unseen₂+30) := by omega

theorem commission_archive_reuse (visits : Nat) :
    20*((2+3+1+360+575+9)+(2+3+580)+(2+3+464)) = 40080 ∧
    (1000*(20*202) < 220*visits ↔ 18364 ≤ visits) := by omega

/-- Each row represents one distinct offer on one comparator/campaign root.
A veto covers every admissible finish of the comparator. An implication
covers that offer when a comparator success entails a chosen success. -/
inductive OfferEvidence where
  | unknown | impliesChosen | veto
  deriving DecidableEq

structure AlignedOffer where
  offerId : Nat
  observed : Bool
  evidence : OfferEvidence

private def permittedOutcome (r : AlignedOffer) (other : Bool) : Prop :=
  match r.evidence with
  | .unknown => True
  | .impliesChosen => other = true → r.observed = true
  | .veto => other = false

private def upperOutcome (r : AlignedOffer) : Bool :=
  match r.evidence with
  | .unknown => true
  | .impliesChosen => r.observed
  | .veto => false

theorem offer_pointwise_max (r : AlignedOffer) :
    permittedOutcome r (upperOutcome r) ∧
    ∀ v, permittedOutcome r v → v.toNat ≤ (upperOutcome r).toNat := by
  rcases r with ⟨id,o,e⟩
  cases e <;> cases o <;> dsimp only [permittedOutcome,upperOutcome] <;> decide

/-- The all-unknown-true completion attains the upper score in this
abstraction. Any extra cross-offer constraints can only shrink it. -/
theorem offer_score_envelope (rows : List AlignedOffer) (v : AlignedOffer → Bool)
    (ok : ∀ r ∈ rows, permittedOutcome r (v r)) :
    (rows.map (fun r => (v r).toNat)).sum ≤ (rows.map (fun r => (upperOutcome r).toNat)).sum ∧
    ∀ r ∈ rows, permittedOutcome r (upperOutcome r) := by
  refine ⟨?_, fun r _ => (offer_pointwise_max r).1⟩
  induction rows with
  | nil => simp
  | cons x xs ih =>
    have h := (offer_pointwise_max x).2 (v x) (ok x (by simp))
    exact Nat.add_le_add h (ih (fun r mem => ok r (by simp [mem])))

/-- Disjoint classes: absorbing veto, implication to the factual bit,
and unconstrained. Coarsening to the chosen total s allows at most
min m s matched successes. -/
theorem offer_count_bound (n veto m s hm hu : Nat) (inventory : veto+m ≤ n)
    (matched : hm ≤ m) (observed : hm ≤ s) (uncovered : hu ≤ n-veto-m) :
    hm+hu ≤ n-(veto+(m-s)) := by omega

theorem offer_counts_attained (n veto m s : Nat) (inventory : veto+m ≤ n) (scores : s ≤ n) :
    min m s ≤ m ∧ s-min m s ≤ n-m ∧ min m s + (s-min m s) = s ∧
    min m s + (n-veto-m) = n-(veto+(m-s)) := by omega

/-- Distinct failure credits on the two unseen roots for each fixed
policy. The comparator is held fixed over the complete archive. -/
theorem offer_archive_loss (chosen k l zk zl : Nat)
    (keep : k+zk ≤ chosen+4020) (later : l+zl ≤ chosen+4040) :
    max k l ≤ chosen + max (4020-zk) (4040-zl) := by omega

/-- With direct roots only, the other action's total can reach 116 on
each untouched S campaign. mK is on the factual keep root and bounds L. -/
def directOfferDebt (mK mL : Nat) : Nat :=
  max (20*(201-(mL-6))) (20*(202-(mK-5)))

theorem offer_direct_binding (mK mL : Nat) (loK : 6 ≤ mK) (loL : 6 ≤ mL)
    (hiK : mK ≤ 116) (hiL : mL ≤ 116) :
    directOfferDebt mK mL = 20*(207-min mK mL) := by
  unfold directOfferDebt
  omega

/-- Per direct campaign: one sealed query; capture, maintenance and
validation for four shared dependencies and all attempted offer entries. -/
def offerCharge (attempts extraEdges : Nat) := 1+3*(4+attempts+extraEdges)

theorem offer_budget_frontier (n : Nat) :
    (585+offerCharge n n ≤ 950 ↔ n ≤ 58) ∧
    (469+offerCharge n n ≤ 950 ↔ n ≤ 78) ∧
    585+offerCharge 116 0 = 946 ∧ 469+offerCharge 116 0 = 830 ∧
    950+offerCharge 1 0 > 950 := by unfold offerCharge; omega

theorem offer_expiry_target (mK mL : Nat) (hiK : mK ≤ 116) (hiL : mL ≤ 116) :
    1000*directOfferDebt mK mL < 220*10000 ↔ 98 ≤ mK ∧ 98 ≤ mL := by
  unfold directOfferDebt
  omega

theorem offer_reuse_frontier (r : Nat) :
    (1000*directOfferDebt 0 0 < 220*r ↔ 18364 ≤ r) ∧
    (1000*directOfferDebt 98 98 < 220*r ↔ 9910 ≤ r) ∧
    (1000*directOfferDebt 100 100 < 220*r ↔ 9728 ≤ r) ∧
    (1000*directOfferDebt 116 116 < 220*r ↔ 8273 ≤ r) ∧
    (1000*directOfferDebt 58 78 < 220*r ↔ 13546 ≤ r) := by
  change (1000*4040 < 220*r ↔ _) ∧ (1000*2180 < 220*r ↔ _) ∧
    (1000*2140 < 220*r ↔ _) ∧ (1000*1820 < 220*r ↔ _) ∧ (1000*2980 < 220*r ↔ _)
  omega

theorem offer_expiring_reservations (booked lost loss : Nat) (valid : lost ≤ booked) :
    1000*loss < 220*(booked-lost) ↔ 1000*loss+220*lost < 220*booked := by omega

structure OfferBlockBounds where
  altKeepOnStudy : Nat
  altLaterOnStudy : Nat
  altKeepOnLater : Nat
  altLaterOnKeep : Nat
  keepCredits : Nat
  laterCredits : Nat

private def OfferBlockBounds.sound (b : OfferBlockBounds) :=
  b.altKeepOnStudy+b.altKeepOnLater+b.keepCredits ≤ 232 ∧
  b.altLaterOnStudy+b.altLaterOnKeep+b.laterCredits ≤ 232

/-- Fit each root's 116-bit envelope, add the factual direct scores,
then add all blocks for a single fixed policy. Credits can be uneven. -/
theorem offer_archive_fold (blocks : List OfferBlockBounds) (ok : ∀ b ∈ blocks, b.sound) :
    (blocks.map (fun b => 5+b.altKeepOnStudy+b.altKeepOnLater)).sum +
      (blocks.map OfferBlockBounds.keepCredits).sum ≤ 36*blocks.length+201*blocks.length ∧
    (blocks.map (fun b => 6+b.altLaterOnStudy+b.altLaterOnKeep)).sum +
      (blocks.map OfferBlockBounds.laterCredits).sum ≤ 36*blocks.length+202*blocks.length := by
  induction blocks with
  | nil => simp
  | cons b bs ih =>
    have ⟨k,l⟩ := ok b (by simp)
    have ⟨ks,ls⟩ := ih (fun x mem => ok x (by simp [mem]))
    simp only [List.length_cons,List.map_cons,List.sum_cons]
    constructor <;> omega

/-- Once both direct roots are fully covered, repaying before 8,000
uses requires more certified failures in each of the two S columns. -/
theorem offer_study_residual (keep later : Nat) :
    1000*max (1820-keep) (1820-later) < 220*8000 ↔ 61 ≤ keep ∧ 61 ≤ later := by omega

theorem offer_expiry_cost :
    20*(950+585+469+2*offerCharge 100 0) = 52600 ∧
    469+offerCharge 100 0+1 ≤ 950 ∧ 469+offerCharge 100 0+2*10000+1 > 950 ∧
    34-2-18-1-3-6 < 8 := by decide

/-- A fixed verifier fragment over the offer's immutable authorized budget.
A choice covers both legal successors. Unknown work can still succeed. -/
inductive PaidVerifier where
  | terminal (hit : Bool)
  | unknown
  | requiresCap (floor : Nat) (next : PaidVerifier)
  | choice (left right : PaidVerifier)
  deriving DecidableEq

def paidMayHit (cap : Nat) : PaidVerifier → Bool
  | .terminal hit => hit
  | .unknown => true
  | .requiresCap floor next => decide (floor ≤ cap) && paidMayHit cap next
  | .choice left right => paidMayHit cap left || paidMayHit cap right

def paidRun (cap : Nat) (hidden : Bool) : PaidVerifier → List Bool → Bool
  | .terminal hit, _ => hit
  | .unknown, _ => hidden
  | .requiresCap floor next, bits => decide (floor ≤ cap) && paidRun cap hidden next bits
  | .choice left _, true :: rest => paidRun cap hidden left rest
  | .choice _ right, [] => paidRun cap hidden right []
  | .choice _ right, false :: rest => paidRun cap hidden right rest

theorem prepaid_possible (cap : Nat) (p : PaidVerifier) :
    paidMayHit cap p = true ↔ ∃ tape hidden, paidRun cap hidden p tape = true := by
  induction p with
  | terminal hit => cases hit <;> simp [paidMayHit,paidRun]
  | unknown => simp [paidMayHit,paidRun]
  | requiresCap floor next ih =>
    by_cases h : floor ≤ cap <;> simp [paidMayHit,paidRun,h,ih]
  | choice l r il ir =>
    simp only [paidMayHit,Bool.or_eq_true,il,ir]
    constructor
    · rintro (⟨t,b,h⟩ | ⟨t,b,h⟩)
      · exact ⟨true::t,b,h⟩
      · exact ⟨false::t,b,h⟩
    · rintro ⟨t,b,h⟩
      cases t with
      | nil => exact Or.inr ⟨[],b,h⟩
      | cons bit rest =>
        cases bit with
        | false => exact Or.inr ⟨rest,b,h⟩
        | true => exact Or.inl ⟨rest,b,h⟩

theorem prepaid_forced_failure (cap : Nat) (p : PaidVerifier) :
    paidMayHit cap p = false ↔ ∀ tape hidden, paidRun cap hidden p tape = false := by
  have h := prepaid_possible cap p
  constructor
  · intro no t b
    cases hit : paidRun cap b p t with
    | false => rfl
    | true => have yes := h.mpr ⟨t,b,hit⟩; simp_all
  · intro all
    cases yes : paidMayHit cap p with
    | false => rfl
    | true => obtain ⟨t,b,hit⟩ := h.mp yes; simp_all

/-- Both completions have the very same paid cap, chosen checkpoint and
committed authorization. Even knowing the *entire* guard program cannot
remove an unobserved bypass. Its branch selection need not be logged. -/
theorem prepaid_same_archive :
    let p := PaidVerifier.choice (.requiresCap 4 .unknown) (.terminal true)
    paidRun 3 true p [true] = false ∧ paidRun 3 true p [false] = true ∧
    paidMayHit 3 p = true ∧
    paidMayHit 3 (.choice (.requiresCap 6 .unknown) (.requiresCap 4 (.requiresCap 7 .unknown))) = false ∧
    paidMayHit 3 (.requiresCap 5 .unknown) = false ∧
    paidMayHit 5 (.choice (.requiresCap 6 .unknown) (.requiresCap 4 (.requiresCap 7 .unknown))) = false ∧
    paidMayHit 5 (.requiresCap 5 .unknown) = true := by decide

/-- Sound certificates over a visible projection must be valid in *all*
its compatible completions. This applies even to a richer chosen trace. -/
theorem prepaid_no_credit (visible : W → V) (claim : V → I → Bool) (hit : W → I → Bool)
    (sound : ∀ w i, claim (visible w) i = true → hit w i = false)
    (good actual : W) (same : visible good = visible actual) (all : ∀ i, hit good i = true) :
    ∀ i, claim (visible actual) i = false := by
  intro i
  cases c : claim (visible actual) i with
  | false => rfl
  | true =>
    have f := sound good i (same ▸ c)
    simp [all] at f

/-- Count on a canonical inventory of distinct (campaign,offer) identities
for one fixed comparator. Duplicate reads cannot change existential support. -/
theorem prepaid_duplicate (rows : List R) (r : R) (ok : R → Bool) (mem : r ∈ rows) :
    (r::rows).any ok = rows.any ok := by
  cases h : ok r with
  | false => simp [h]
  | true =>
    have a : rows.any ok = true := List.any_eq_true.mpr ⟨r,mem,h⟩
    simp [h,a]

theorem prepaid_credit_bound [DecidableEq I] (deliveries : List I) (cert failures : I → Bool)
    (sound : ∀ i, cert i = true → failures i = true) :
    deliveries.eraseDups.countP cert ≤ deliveries.eraseDups.countP failures := by
  suffices count : ∀ ids : List I, ids.countP cert ≤ ids.countP failures from count _
  intro ids
  induction ids with
  | nil => simp
  | cons i is ih =>
    have row := sound i
    cases c : cert i <;> cases f : failures i <;> simp_all <;> omega

/-- Local fees for a prepaid, retrievable snapshot. Six per pair inspection
includes two source reads, two membership updates, and two validations.
The final reader checks twenty distinct source summaries and closes once. -/
def prepaidReader (tries : Nat) := 6+6*tries
def prepaidReconcile (sources : Nat) := 3*sources+1

theorem prepaid_reader_capacity (tries : Nat) :
    (950+prepaidReader tries > 950) ∧ (946+prepaidReader tries > 950) ∧
    (830+prepaidReader tries ≤ 950 ↔ tries ≤ 19) ∧
    (830+prepaidReader tries+prepaidReconcile 20+1 ≤ 950 ↔ tries ≤ 8) := by
  unfold prepaidReader prepaidReconcile
  omega

theorem prepaid_reader_ledger :
    19*3+4 = 61 ∧ 950+946+830 = 2726 ∧
    830+prepaidReader 3 = 854 ∧ 830+prepaidReader 4+prepaidReconcile 20 = 921 ∧
    54520+20*6+61*6+prepaidReconcile 20 = 55067 ∧
    19*(950+946+854)+(950+946+921) = 55067 ∧
    19*19+8 = 369 ∧ 116*20 = 2320 ∧
    116*20-(19*19+8) ≥ 61 := by decide

theorem prepaid_payback (k l : Nat) :
    1000*max (1820-k) (1820-l) < 220*8000 ↔ 61 ≤ min k l := by
  rw [offer_study_residual]
  omega

theorem prepaid_border (n : Nat) :
    (1000*1759 < 220*n ↔ 7996 ≤ n) ∧
    (1000*1820 < 220*n ↔ 8273 ≤ n) ∧
    220*8000 = 1000*1760 ∧ 220*8000+1000*60 = 1000*1820 := by omega

/-- An online posting accumulates distinct slot identities from admitted immutable
settlements. Its membership can be checked without knowing a candidate location. -/
def settledPosts (eligible : R → Bool) (slot : R → I) (rows : List R) (i : I)
    [DecidableEq I] : Bool :=
  rows.any (fun r => eligible r && decide (slot r = i))

theorem settlement_post_exact [DecidableEq I] (eligible : R → Bool) (slot : R → I)
    (rows : List R) (i : I) :
    settledPosts eligible slot rows i = true ↔ ∃ r ∈ rows, eligible r = true ∧ slot r = i := by
  simp [settledPosts]

theorem settlement_post_update [DecidableEq I] (eligible : R → Bool) (slot : R → I)
    (r : R) (rows : List R) (i : I) :
    settledPosts eligible slot (rows ++ [r]) i =
      (settledPosts eligible slot rows i || (eligible r && decide (slot r = i))) := by
  simp [settledPosts]

/-- One range bucket suffices for the two frozen policy programs in the example.
Eligibility is a candidate filter. The final test uses the original comparator. -/
def settlementKeep := PaidVerifier.choice (.requiresCap 6 .unknown) (.requiresCap 4 (.requiresCap 7 .unknown))
def settlementLater := PaidVerifier.requiresCap 5 .unknown

theorem settlement_guard_index (cap : Nat) (p : PaidVerifier)
    (fixed : p = settlementKeep ∨ p = settlementLater) :
    (cap < 6 ∧ paidMayHit cap p = false) ↔ ∀ tape hidden, paidRun cap hidden p tape = false := by
  rw [← prepaid_forced_failure]
  constructor
  · exact And.right
  · intro no
    refine ⟨?_,no⟩
    rcases fixed with rfl | rfl <;>
      simp [settlementKeep,settlementLater,paidMayHit] at no <;> omega

/-- On an adaptive scanner's all-miss transcript, making only unqueried
slots eligible leaves its entire sequence of observations unchanged. -/
inductive OfferScan (I : Type) where
  | stop
  | probe (i : I) (onHit onMiss : OfferScan I)

def scanOffers (marked : I → Bool) : OfferScan I → List (I × Bool)
  | .stop => []
  | .probe i yes no => (i,marked i) :: (if marked i then scanOffers marked yes else scanOffers marked no)

theorem settlement_blind_transcript (p : OfferScan I) (marked : I → Bool)
    (miss : ∀ i, (i,false) ∈ scanOffers (fun _ => false) p → marked i = false) :
    scanOffers marked p = scanOffers (fun _ => false) p := by
  induction p with
  | stop => rfl
  | probe i yes no _ ih =>
    have here := miss i (by simp [scanOffers])
    have rest := ih (fun j h => miss j (by simp [scanOffers,h]))
    simp [scanOffers,here,rest]

theorem settlement_blind_floor (total checked qualifying seen unseen : Nat)
    (partition : qualifying = seen + unseen) (outside : unseen ≤ total - checked) :
    qualifying - (total - checked) ≤ seen := by omega

theorem settlement_blind_frontier (qualifying : Nat) :
    (61 ≤ qualifying - (1500-369) ↔ 1192 ≤ qualifying) ∧
    (61 ≤ qualifying - (2320-369) ↔ 2012 ≤ qualifying) := by omega

/-- All producer quote components are hundredths of one original resource unit.
875 units outside settlement include service, assignment and every prior reserve. -/
def settlementProducer (setup perSlot sealFee retention exceptions : Nat) :=
  87500 + setup + 75*perSlot + sealFee + retention + exceptions

theorem settlement_source_frontier (setup perSlot sealFee retention exceptions : Nat) :
    settlementProducer setup perSlot sealFee retention exceptions ≤ 95000 ↔
      setup + 75*perSlot + sealFee + retention + exceptions ≤ 7500 := by
  unfold settlementProducer
  omega

theorem settlement_source_quotes (exceptions : Nat) :
    settlementProducer 100 (100+100+100) 100 100 0 = 110300 ∧
    (settlementProducer 100 (60+12+12+12) 100 100 exceptions ≤ 95000 ↔ exceptions = 0) := by
  unfold settlementProducer
  omega

theorem settlement_reserved_prefix (n : Nat) (within : n ≤ 75) :
    100 + 96*n + 96*(75-n) + 200 = 7500 := by omega

theorem settlement_reader_frontier (attempts : Nat) :
    (830+6+2+7*attempts ≤ 950 ↔ attempts ≤ 16) ∧
    (830+6+2+7*attempts+61 ≤ 950 ↔ attempts ≤ 7) := by omega

theorem settlement_comparison :
    20*75-369 = 1131 ∧ 20*116-369 = 1951 ∧
    54520+20*6+369*6+61 = 56915 ∧
    0+3*4+15*3+4 = 61 ∧
    838+3*866+15*859+927+20*(950+946) = 55168 ∧
    54520+20*(6+2)+61*7+61 = 55168 := by decide

/-- The indivisible original 75 units still settle the 75 chosen outcomes.
Only a fulfilled obligation with matching scope, result and lifetime is covered.
Use canonical work identities, so duplicates never create a second discount. -/
def summaryExtra [DecidableEq O] (needs : List O) (covered : O → Bool) (fee : O → Nat) :=
  (needs.eraseDups.map (fun o => if covered o then 0 else fee o)).sum

theorem summary_original_budget [DecidableEq O] (needs : List O) (covered : O → Bool) (fee : O → Nat)
    (positive : ∀ o, 0 < fee o) :
    875 + 75 + summaryExtra needs covered fee ≤ 950 ↔ ∀ o ∈ needs.eraseDups, covered o = true := by
  have zero : 875 + 75 + summaryExtra needs covered fee ≤ 950 ↔ summaryExtra needs covered fee = 0 := by omega
  rw [zero,summaryExtra,List.sum_eq_zero_iff_forall_eq_nat]
  simp only [List.mem_map,forall_exists_index,and_imp,forall_apply_eq_imp_iff₂]
  constructor
  · intro h o mem
    specialize h o mem
    cases hc : covered o <;> simp_all [Nat.ne_of_gt (positive o)]
  · intro h o mem
    simp [h o mem]

/-- On the original, atomic first-admission transition, one membership
decision suffices for both counters when their inputs are immutable. -/
theorem summary_shared_freshness [DecidableEq I] (seen : List I) (i : I) (reject : I → Bool) :
    (if i ∈ seen then seen else i::seen).countP reject =
      seen.countP reject + (if i ∈ seen then 0 else (reject i).toNat) := by
  by_cases h : i ∈ seen <;> cases v : reject i <;> simp [h,v]

structure CapPlanes where
  b0 : BitVec 64
  b1 : BitVec 64
  b2 : BitVec 64
  b3 : BitVec 64

def planeCap (s : CapPlanes) (i : Nat) :=
  (s.b0.getLsbD i).toNat + 2*(s.b1.getLsbD i).toNat +
  4*(s.b2.getLsbD i).toNat + 8*(s.b3.getLsbD i).toNat

def keepMask (m : BitVec 64) (s : CapPlanes) := m &&& ~~~(s.b3 ||| (s.b2 &&& s.b1))
def deferMask (m : BitVec 64) (s : CapPlanes) := keepMask m s &&& ~~~(s.b2 &&& s.b0)

theorem summary_word_verdict (s : CapPlanes) (m : BitVec 64) (i : Nat) (small : i < 64) :
    (keepMask m s).getLsbD i = (m.getLsbD i && !paidMayHit (planeCap s i) settlementKeep) ∧
    (deferMask m s).getLsbD i = (m.getLsbD i && !paidMayHit (planeCap s i) settlementLater) := by
  simp only [deferMask,keepMask,BitVec.getLsbD_and,BitVec.getLsbD_or,BitVec.getLsbD_not,
    decide_eq_true small,Bool.true_and,planeCap]
  cases m.getLsbD i <;> cases s.b0.getLsbD i <;> cases s.b1.getLsbD i <;>
    cases s.b2.getLsbD i <;> cases s.b3.getLsbD i <;> decide

/-- Population count as its specification. One charged operation per fixed
64-bit mask only under the reader tariff; no complexity hypothesis in the proof. -/
def wordCount (word : BitVec 64) := (List.range 64).countP word.getLsbD

theorem summary_count_exact (s : CapPlanes) (m : BitVec 64) :
    wordCount (keepMask m s) = (List.range 64).countP (fun i => m.getLsbD i && !paidMayHit (planeCap s i) settlementKeep) ∧
    wordCount (deferMask m s) = (List.range 64).countP (fun i => m.getLsbD i && !paidMayHit (planeCap s i) settlementLater) := by
  constructor
  · apply List.countP_congr
    intro i h
    rw [(summary_word_verdict s m i (List.mem_range.mp h)).1]
  · apply List.countP_congr
    intro i h
    rw [(summary_word_verdict s m i (List.mem_range.mp h)).2]

theorem summary_slot_bijection (i : Nat) :
    (i < 75 ↔ i/64 < 2 ∧ i%64 < (if i/64 = 0 then 64 else 11)) ∧
    i/64 * 64 + i%64 = i := by
  constructor
  · split <;> omega
  · omega

theorem summary_reader_limit (groupFee : Nat) :
    (830+9+2*groupFee+61 ≤ 950 ↔ groupFee ≤ 25) ∧
    (830+9+2*groupFee ≤ 950 ↔ groupFee ≤ 55) := by omega

theorem summary_joint_warrant (visible : W → V) (counts : W → Nat × Nat) (v : V) :
    (∃ grant : V → Bool, grant v = true ∧
      ∀ w, grant (visible w) = true → 61 ≤ (counts w).1 ∧ 61 ≤ (counts w).2) ↔
    ∀ w, visible w = v → 61 ≤ (counts w).1 ∧ 61 ≤ (counts w).2 := by
  classical
  constructor
  · rintro ⟨grant,yes,safe⟩ w h
    exact safe w (h ▸ yes)
  · intro safe
    exact ⟨fun u => decide (u = v),by simp,fun w h => safe w (of_decide_eq_true h)⟩

theorem summary_concentrated_ledger :
    4+1+4+1+4+11 = 25 ∧ 830+9+2*25 = 889 ∧ 889+61 = 950 ∧
    20*(950+946)+19*889+950 = 55761 ∧
    8000*220 - 1000*(1820-61) = 1000 ∧
    8000*220 = 1000*(1820-60) ∧ 1000*(1820-0) - 8000*220 = 60000 := by decide

/-- Offline evidence check. The archived API reply and the two journal lists
are compared by value; no service or model is started. -/
private def scalarHttpEvidence (input : String) : Except String Unit := do
  let doc ← Lean.Json.parse input
  let v1 ← doc.getObjVal? "revision_1"
  let v2 ← doc.getObjVal? "revision_2"
  let plan ← v1.getObjValAs? String "plan_id"
  let w1 ← doc.getObjValAs? (Array Lean.Json) "writes_before_update"
  let w2 ← doc.getObjValAs? (Array Lean.Json) "writes_after_update"
  unless w1 == w2 && w1.size == 3 && (← v2.getObjValAs? String "plan_id") == plan do
    throw "unexpected plan or write journal"
  let mut ids : List String := []
  for (v,rev) in [(v1,1),(v2,2)] do
    unless (← v.getObjValAs? Nat "revision") == rev && (← v.getObjValAs? Nat "tool_calls") == 3 do
      throw "unexpected revision or tool-call count"
    let rows ← v.getObjVal? "clauses"
    unless (← rows.getObj?).size == 3 do throw "unexpected clause inventory"
    for (key,cap) in [("A",300),("B",200),("C",200)] do
      let row ← rows.getObjVal? key
      let r ← row.getObjVal? "receipt"
      let wid ← r.getObjValAs? String "write_id"
      let args ← r.getObjVal? "arguments"
      unless (← r.getObj?).size == 6 && (← row.getObjValAs? String "id") == key && (← row.getObjValAs? Nat "budget") == cap &&
          (← r.getObjValAs? String "request_id") == key && (← r.getObjValAs? String "session_id") == plan &&
          (← r.getObjValAs? String "tool") == "record-budget-authorization" &&
          (← r.getObjValAs? Nat "committed_ms") > 0 && w1.contains r &&
          args == Lean.Json.mkObj [("clause", Lean.toJson key),("budget", Lean.toJson cap)] do
        throw "unbound clause authorization"
      ids := wid :: ids
  unless ids.eraseDups.length == 3 do throw "unexpected number of distinct writes"

#eval show IO Unit from do
  match scalarHttpEvidence (include_str "../../evidence/plan-revision-http.json") with
  | .ok _ => IO.println "scalar-http-evidence: 6 rows, 3 scoped writes across 2 revisions"
  | .error e => throw (IO.userError e)

/-- An unseen independent scalar can always be completed as a non-exclusion.
This bounds even an adaptive reader at its realized transcript: all of its
visited scalar values are held fixed, including repeated queries. -/
theorem scalar_receipt_query_floor [DecidableEq I] (panel inspected : List I)
    (unique : panel.Nodup) (value : I → Bool) (guaranteed : Nat)
    (sound : ∀ completion : I → Bool, (∀ i ∈ inspected, completion i = value i) →
      guaranteed ≤ panel.countP completion) : guaranteed ≤ inspected.length := by
  let lower := fun i => decide (i ∈ inspected) && value i
  have bound := sound lower (fun i hi => by simp [lower,hi])
  rw [List.countP_eq_length_filter] at bound
  apply Nat.le_trans bound
  apply (List.filter_sublist.nodup unique).length_le_of_subset
  intro i hi
  have h := (List.mem_filter.mp hi).2
  by_cases present : i ∈ inspected
  · exact present
  · simp [lower,present] at h

/-- For any order with 60 exclusions in its 74 distinct observations, the
last independent slot can change whether the second comparator reaches 61. -/
theorem scalar_last_pivot [DecidableEq I] (seen : List I) (last : I) (observed : I → Bool)
    (fresh : last ∉ seen) (lengthSeen : seen.length = 74) (hits : seen.countP observed = 60) :
    ∃ lo hi : I → Bool, (∀ i ∈ seen, lo i = hi i) ∧
      (seen ++ [last]).length = 75 ∧
      (seen ++ [last]).countP lo = 60 ∧ (seen ++ [last]).countP hi = 61 := by
  let f (b : Bool) (i : I) := if i = last then b else observed i
  have agreement (b : Bool) (i : I) (mem : i ∈ seen) : f b i = observed i := by
    have ne : i ≠ last := fun e => fresh (e ▸ mem)
    simp [f,ne]
  have tally (b : Bool) : seen.countP (f b) = 60 := by
    rw [← hits]
    exact List.countP_congr (fun i h => by rw [agreement b i h])
  refine ⟨f false,f true,fun i h => (agreement false i h).trans (agreement true i h).symm,?_,?_,?_⟩
  · simp [lengthSeen]
  · rw [List.countP_append,tally false]
    simp [f]
  · rw [List.countP_append,tally true]
    simp [f]

/-- A live plan and the write journal have independent destruction events.
A separately retained, scoped copy may still be visible after either. -/
structure ScalarCustody where
  plan : Bool
  journal : Bool
  copyHeld : Bool
  deriving DecidableEq
inductive ScalarEvent where
  | revise | disconnect | resetFacts | closePlan | loseOwner | clearWrites | restart
def scalarAfter (s : ScalarCustody) : ScalarEvent → ScalarCustody
  | .revise | .disconnect | .resetFacts => s
  | .closePlan | .loseOwner => {s with plan := false}
  | .clearWrites => {s with journal := false}
  | .restart => {s with plan := false, journal := false}

theorem scalar_custody_boundary (held : Bool) :
    let s : ScalarCustody := ⟨true,true,held⟩
    scalarAfter s .revise = s ∧ scalarAfter s .resetFacts = s ∧ scalarAfter s .disconnect = s ∧
    scalarAfter s .clearWrites = ⟨true,false,held⟩ ∧ scalarAfter s .closePlan = ⟨false,true,held⟩ ∧
    scalarAfter (scalarAfter s .closePlan) .clearWrites = scalarAfter s .restart ∧
    scalarAfter s .restart = ⟨false,false,held⟩ := by simp [scalarAfter]

/-- p is the price for all uncovered source obligations at this horizon.
Positive capture, a shared lease or per-row extensions all bill this source. -/
theorem scalar_separate_ledgers (p attempts overhead : Nat) :
    (950 + p ≤ 950 ∧ 830 + prepaidReader attempts + 61 + overhead ≤ 950) ↔
      p = 0 ∧ 6*attempts+overhead ≤ 53 := by unfold prepaidReader; omega

theorem scalar_pin_units (shared unit missing : Nat) (cost : 0 < unit) :
    950 + shared + unit*missing ≤ 950 ↔ shared = 0 ∧ missing = 0 := by
  constructor
  · intro fits
    have zero : unit*missing = 0 := by omega
    exact ⟨by omega,(Nat.mul_eq_zero.mp zero).resolve_left (Nat.ne_of_gt cost)⟩
  · rintro ⟨rfl,rfl⟩
    simp

theorem scalar_concentrated_min (attempts : Nat) (enough : 61 ≤ attempts) :
    1263 ≤ 830 + prepaidReader attempts + 61 ∧
    952 ≤ 830 + attempts + 61 := by unfold prepaidReader; omega

theorem scalar_frontiers (attempts : Nat) :
    (830 + prepaidReader attempts + 61 ≤ 950 ↔ attempts ≤ 8) ∧
    (830 + prepaidReader attempts ≤ 950 ↔ attempts ≤ 19) ∧
    (1000*(1820-8) > 220*8000) := by unfold prepaidReader; omega

theorem scalar_audit_prices :
    prepaidReader 61 = 372 ∧ 830 + 372 + 61 = 1263 ∧ 1263-950 = 313 ∧
    830 + prepaidReader 75 + 61 = 1347 ∧ 1347-950 = 397 ∧
    830 + prepaidReader 8 + 61 = 945 ∧ 830 + prepaidReader 19 = 950 ∧
    830 + prepaidReader 61 = 1202 ∧ 950+61 = 1011 ∧ 950+75 = 1025 ∧
    20*(950+946)+19*(830+prepaidReader 0)+945 = 54749 ∧
    20*(950+946)+19*(830+prepaidReader 0)+1263 = 55067 ∧
    1000*(1820-8) - 220*8000 = 52000 := by decide

/-- A prospective grant identifies the enrolled source role. The publication
resolves that role to its concrete root after randomization. -/
structure ShardLease where
  reader : Nat
  roleKey : Nat
  registered : Nat
  ownClose : Nat
  spendThrough : Nat
  readThrough : Nat
  reserved : Nat

def shardOwner (slot : Nat) := 10 + slot % 8

def shardRead (g : ShardLease) (reader role slot arrival now debit : Nat) : Prop :=
  reader = g.reader ∧ role = g.roleKey ∧ slot < 75 ∧ reader = shardOwner slot ∧
  g.registered < g.ownClose ∧ g.registered < arrival ∧ arrival ≤ now ∧
  now ≤ g.spendThrough ∧ now ≤ g.readThrough ∧ debit ≤ g.reserved

theorem shard_authority (g : ShardLease) (r k i arrival t fee : Nat)
    (h : shardRead g r k i arrival t fee) :
    r = g.reader ∧ r = shardOwner i ∧ k = g.roleKey ∧ g.registered < arrival ∧
    arrival ≤ t ∧ t ≤ g.spendThrough ∧ t ≤ g.readThrough ∧ fee ≤ g.reserved := by
  rcases h with ⟨hr,hk,_,ho,_,ha,ht,hs,hv,hf⟩
  exact ⟨hr,ho,hk,ha,ht,hs,hv,hf⟩

theorem shard_closed (g : ShardLease) (r k i arrival t fee : Nat)
    (h : g.spendThrough < t ∨ g.readThrough < t ∨ arrival ≤ g.registered ∨
         g.ownClose ≤ g.registered ∨ t < arrival ∨ g.reserved < fee) :
    ¬ shardRead g r k i arrival t fee := by
  intro ok
  unfold shardRead at ok
  omega

theorem shard_spend (base hold fee : Nat) (admit : base + hold ≤ 950)
    (available : fee ≤ hold) :
    (base + fee) + (hold - fee) = base + hold ∧ base + fee ≤ 950 := by omega

/-- An authenticated reader may report only a verdict established for its assigned
slot. The reducer counts membership once in each original comparator column. -/
theorem shard_merge_exact (own : I → R) (proved : R → I → Prop) (fails : I → Prop)
    (sound : ∀ r i, proved r i → r = own i ∧ fails i)
    (complete : ∀ i, fails i → proved (own i) i) (i : I) :
    ((∃ r, proved r i) ↔ fails i) ∧
    (∀ r s, proved r i → proved s i → r = s) := by
  constructor
  · exact ⟨fun ⟨r,h⟩ => (sound r i h).2, fun h => ⟨own i, complete i h⟩⟩
  · exact fun r s hr hs => (sound r i hr).1.trans (sound s i hs).1.symm

/-- Reduce authenticated verifier output over the enrolled slot domain once.
This law applies separately to each original policy and to any receipt values. -/
def shardFlag (owner : I → Nat) (verdict : I → Bool) (delivered : List Nat) (i : I) :=
  delivered.contains (owner i) && verdict i

theorem shard_delivery_count (panel : List I) (owner : I → Nat) (verdict : I → Bool)
    (delivered : List Nat) (covers : ∀ i ∈ panel, owner i ∈ delivered) :
    panel.countP (shardFlag owner verdict delivered) = panel.countP verdict := by
  induction panel with
  | nil => simp
  | cons i xs ih =>
    have here := covers i (by simp)
    have rest : ∀ x ∈ xs, owner x ∈ delivered := fun x hx => covers x (by simp [hx])
    simp [List.countP_cons, shardFlag, here] at *
    exact ih rest

theorem shard_replay_flag (owner : I → Nat) (verdict : I → Bool) (delivered : List Nat)
    (r : Nat) (seen : r ∈ delivered) (i : I) :
    shardFlag owner verdict (r :: delivered) i = shardFlag owner verdict delivered i := by
  by_cases h : r = owner i
  · subst r
    simp [shardFlag, seen]
  · simp [shardFlag, Ne.symm h]

def shardSlots (b : Nat) := (List.range 75).filter (fun i => shardOwner i == b)

def shardInvoice (b : Nat) :=
  let ticks := 40 - (2*b+1)
  836 + (if b = 8 then 3 + ticks + 75
    else if b = 9 then 3 + ticks + 8 + 75
    else if 10 ≤ b ∧ b < 18 then 9 + ticks + 8*(shardSlots b).length
    else if b = 19 then 61 + 2 + 6*8 else 0)

theorem shard_per_book :
    ((List.range 8).map (fun j => (shardSlots (10+j)).length)) = [10,10,10,9,9,9,9,9] ∧
    (List.range 20).map shardInvoice =
      [836,836,836,836,836,836,836,836,937,943,944,942,940,930,928,926,924,922,836,947] ∧
    (List.range 20).all (fun b => decide (shardInvoice b ≤ 950)) = true ∧
    20*(950+946) + ((List.range 20).map shardInvoice).sum = 55727 := by decide

theorem shard_sensitivity (sourceExtra finalExtra : Nat) :
    ((950 + sourceExtra ≤ 950 ∧ shardInvoice 19 + finalExtra ≤ 950) ↔
      sourceExtra = 0 ∧ finalExtra ≤ 3) := by
  change ((950 + sourceExtra ≤ 950 ∧ 947 + finalExtra ≤ 950) ↔ _)
  omega

theorem shard_repayment (k l : Nat) :
    (1000*max (1820-k) (1820-l) < 8000*220 ↔ 61 ≤ k ∧ 61 ≤ l) ∧
    (8000*220 = 1000*(1820-61)+1000 ∧ 8000*220 = 1000*(1820-60)) := by
  constructor
  · have h := prepaid_payback k l
    omega
  · decide

/-- Each admitted arrival carries the immutable verifier object of the named
writer in this generation. An empty cell has no exclusion semantics. -/
def putReturn [DecidableEq I] (cells : I → Option V) (w : I) (v : V) (i : I) : Option V :=
  if i = w then (match cells i with | none => some v | some old => some old) else cells i

theorem return_first_wins [DecidableEq I] (cells : I → Option V) (w : I) (x y : V) :
    putReturn (putReturn cells w x) w y = putReturn cells w x := by
  funext i
  by_cases h : i = w
  · subst i; cases hcell : cells w <;> simp [putReturn,hcell]
  · simp [putReturn,h]

theorem return_distinct_commute [DecidableEq I] (cells : I → Option V)
    (a b : I) (x y : V) (distinct : a ≠ b) :
    putReturn (putReturn cells a x) b y = putReturn (putReturn cells b y) a x := by
  funext i
  by_cases ha : i = a
  · subst i; simp [putReturn,distinct]
  · by_cases hb : i = b
    · subst i; simp [putReturn,Ne.symm distinct]
    · simp [putReturn,ha,hb]

def committedReturns [DecidableEq I] (payload : I → V) : List I → I → Option V
  | [] => fun _ => none
  | w :: earlier => putReturn (committedReturns payload earlier) w (payload w)

theorem return_schedule [DecidableEq I] (payload : I → V) (order : List I) (i : I) :
    committedReturns payload order i = (if i ∈ order then some (payload i) else none) := by
  induction order with
  | nil => simp [committedReturns]
  | cons w xs ih =>
    change putReturn (committedReturns payload xs) w (payload w) i = _
    rw [putReturn, ih]
    by_cases h : i = w <;> by_cases m : i ∈ xs <;> simp_all

/-- The final report uses accepted reads. An untouched cell and one which
commits after the last read give the same evidence at decision time. -/
def readReturns [DecidableEq I] (cells : I → Option V) (order : List I) (i : I) : Option V :=
  if i ∈ order then cells i else none

theorem return_collection_exact [DecidableEq I] (payload : I → V) (writes pulls : List I) (i : I) :
    readReturns (committedReturns payload writes) pulls i = some (payload i) ↔ i ∈ writes ∧ i ∈ pulls := by
  simp only [readReturns, return_schedule]
  by_cases hw : i ∈ writes <;> by_cases hp : i ∈ pulls <;> simp [hw,hp]

theorem return_unseen [DecidableEq I] (cells : I → Option V) (w : I) (v : V)
    (pulls : List I) (missing : w ∉ pulls) :
    readReturns cells pulls = readReturns (putReturn cells w v) pulls := by
  funext i
  by_cases h : i = w
  · subst i; simp [readReturns,missing]
  · simp [readReturns,putReturn,h]

/-- A sequence of accepted reads may interleave with writes. Require each
observation to match the authorized payload at its own linearization point. -/
theorem return_observed_sound (payload : I → V) (cells : Nat → I → Option V)
    (seen : I → Prop) (deadline : Nat)
    (origin : ∀ i, seen i → ∃ t ≤ deadline, cells t i = some (payload i))
    (persistent : ∀ i t, t ≤ deadline → cells t i = some (payload i) →
      cells deadline i = some (payload i)) (roster : List I)
    (complete : ∀ i ∈ roster, seen i) :
    ∀ i ∈ roster, cells deadline i = some (payload i) := by
  intro i hi
  obtain ⟨t,ht,h⟩ := origin i (complete i hi)
  exact persistent i t ht h

/-- Even a query to the missing address cannot distinguish its possible
payloads when every such query precedes its installation. -/
def returnAt [DecidableEq I] (others : Nat → I → Option V) (w : I) (arrives : Nat)
    (value : V) (q : Nat × I) : Option V :=
  if q.2 = w then (if arrives ≤ q.1 then some value else none) else others q.1 q.2

theorem return_late_transcript [DecidableEq I] (others : Nat → I → Option V)
    (w : I) (arrives : Nat) (x y : V) (queries : List (Nat × I))
    (early : ∀ q ∈ queries, q.2 = w → q.1 < arrives) :
    queries.map (returnAt others w arrives x) = queries.map (returnAt others w arrives y) := by
  apply List.map_congr_left
  intro q hq
  by_cases hw : q.2 = w
  · simp [returnAt,hw,Nat.not_le_of_lt (early q hq hw)]
  · simp [returnAt,hw]

def returnWorkerBill (b retries : Nat) := shardInvoice b + 2 + 1 + 3*retries

theorem return_writer_budget :
    (List.range 8).map (fun j => returnWorkerBill (10+j) 1) =
      [950,948,946,936,934,932,930,928] ∧
    (List.range 8).map (fun j => (950-returnWorkerBill (10+j) 0)/3) =
      [1,1,2,5,6,7,7,8] ∧ returnWorkerBill 10 2 = 953 := by decide

/-- Successful lookup is already the first of six old reduction units.
The extra charges are one final roster comparison, empty reads, scheduled
repeat pulls, and local attempts on an already consumed address. -/
def returnFinalBill (emptyReads retries duplicates : Nat) :=
  shardInvoice 19 + 1 + emptyReads + retries + duplicates

theorem return_pull_budget (e r d : Nat) :
    (returnFinalBill e r d ≤ 950 ↔ e+r+d ≤ 2) ∧
    (returnFinalBill e e d ≤ 950 ↔ 2*e+d ≤ 2) := by
  change (947+1+e+r+d ≤ 950 ↔ _) ∧ (947+1+e+e+d ≤ 950 ↔ _)
  omega

theorem return_ingress_budget (resends copies : Nat) :
    (returnWorkerBill 10 resends + 2*copies ≤ 950 ↔ 3*resends + 2*copies ≤ 3) := by
  change (944+2+1+3*resends+2*copies ≤ 950 ↔ _)
  omega

theorem return_campaign_prices :
    55727+8*3+1 = 55752 ∧ 55752+3+2 = 55757 ∧
    returnFinalBill 0 0 0 = 948 ∧ returnFinalBill 1 1 0 = 950 ∧
    returnFinalBill 2 2 0 = 952 ∧
    8000*220 = 1000*(1820-61)+1000 ∧ 1000*(1820-54) = 8000*220+6000 := by decide

/-- Compiling the accepting paths of one immutable scalar guard language. An
empty path admits every natural-number cap. An absent cover must fail admission. -/
def pathPeak : List Nat → Nat := List.foldr max 0

def commonFloor (first : List Nat) : List (List Nat) → Nat
  | [] => pathPeak first
  | p :: ps => min (pathPeak p) (commonFloor first ps)

theorem decision_path_peak (c : Nat) (p : List Nat) :
    c < pathPeak p ↔ ∃ n ∈ p, c < n := by
  induction p with
  | nil => simp [pathPeak]
  | cons n ps ih =>
    change c < max n (pathPeak ps) ↔ _
    have step : c < max n (pathPeak ps) ↔ c < n ∨ c < pathPeak ps := by omega
    simp [step,ih]

theorem decision_compile_cover (c : Nat) (p : List Nat) (ps : List (List Nat)) :
    c < commonFloor p ps ↔ ∀ path ∈ p :: ps, ∃ n ∈ path, c < n := by
  induction ps with
  | nil => simp [commonFloor, decision_path_peak]
  | cons q qs ih =>
    have step : c < min (pathPeak q) (commonFloor p qs) ↔
        c < pathPeak q ∧ c < commonFloor p qs := by omega
    simp only [commonFloor,step,decision_path_peak,ih,List.forall_mem_cons]
    grind

/-- Each published credit uses the same authenticated, distinct input domain.
The implication is required on every admissible input in the frozen generation. -/
theorem decision_count_subset (ids : List I) (k l : I → Bool)
    (nested : ∀ i ∈ ids, l i = true → k i = true) : ids.countP l ≤ ids.countP k := by
  induction ids with
  | nil => simp
  | cons i xs ih =>
    have h := nested i (by simp)
    have t := ih (fun x hx => nested x (by simp [hx]))
    cases hl : l i <;> cases hk : k i <;> simp_all <;> omega

theorem decision_project_loss (debt k l : Nat) (nested : l ≤ k) :
    min k l = l ∧ max (debt-k) (debt-l) = debt-l := by omega

theorem decision_guard_example (c : Nat) :
    (c < commonFloor [5] [] → c < commonFloor [6] [[4,7]]) ∧
    (paidMayHit c settlementLater = false ↔ c < 5) ∧
    (paidMayHit c settlementKeep = false ↔ c < 6) := by
  simp [commonFloor,pathPeak,paidMayHit,settlementKeep,settlementLater] <;> omega

theorem decision_projection_limits :
    (min 61 60 = 60 ∧ (61:Nat) ≠ 60) ∧
    (min 60 61 < 61 ∧ 61 ≤ (61:Nat)) ∧
    max (1822-61 : Nat) (1820-60) ≠ 1820-60 := by decide

def decisionWorker (b width : Nat) := 836+9+(39-2*b)+6*width+3
def decisionCapacity (b : Nat) := (950-decisionWorker b 0-3)/6

theorem decision_capacity_limits :
    (List.range 9).map (fun i => decisionCapacity (10+i)) = [13,13,14,14,14,15,15,15,16] ∧
    decisionWorker 14 15 + 3 = 952 ∧ decisionWorker 18 16 + 3 = 950 := by decide

theorem decision_minimum_roster (ordinary fast work : Nat) (five : ordinary+fast ≤ 5)
    (distinctLate : fast ≤ 3) (limits : work ≤ 14*ordinary+15*fast) :
    work ≤ 73 ∧ 4*16 < 75 := by omega

def decisionInvoice (widths : List Nat) (first b : Nat) :=
  if b = 8 then 937+10
  else if b = 9 then 935+2*widths.length+1
  else if b = 19 then 900+6*widths.length
  else if first ≤ b ∧ b < first+widths.length then decisionWorker b widths[b-first]!
  else 836

def decisionTotal (widths : List Nat) (first : Nat) :=
  20*(950+946) + ((List.range 20).map (decisionInvoice widths first)).sum

theorem decision_campaign_tariff :
    decisionTotal [12,12,12,13,13,13] 12 = 55545 ∧
    decisionTotal [14,15,15,15,16] 14 = 55500 ∧
    [14,15,15,15,16].sum = (75:Nat) ∧ 75*(8-6) = 150 ∧
    55752-55500 = 252 ∧ 55752-54520 = 1232 ∧
    930+2*10 = 950 ∧ 930+2*11 = 952 ∧ 936+2*7 = 950 := by decide

/-- Normalize one authoritative default class plus its complete exception domain.
The common region keeps its multiplicity; no per-offer weight is invented. -/
theorem decision_class_histogram (ids : List I) (exception baseline actual : I → Bool)
    (classBit : Bool) (shared : ∀ i ∈ ids, exception i = false → baseline i = classBit)
    (closed : ∀ i ∈ ids, exception i = false → actual i = baseline i) :
    ids.countP actual =
      (if classBit then ids.countP (fun i => !(exception i)) else 0) +
      ids.countP (fun i => exception i && actual i) := by
  induction ids with
  | nil => simp
  | cons i xs ih =>
    have rest := ih (fun x hx => shared x (by simp [hx])) (fun x hx => closed x (by simp [hx]))
    have common : exception i = false → actual i = classBit := fun h =>
      (closed i (by simp) h).trans (shared i (by simp) h)
    cases he : exception i <;> cases hc : classBit <;> cases ha : actual i <;>
      simp_all <;> omega

/-- In the original shared-suffix constructor both arms call the identical
function on this slot's own immutable input. The function and inputs may vary
freely across models. An override may supply a genuinely different outcome. -/
def familyAlternate (run : X → Bool) (input : I → X) (override : I → Option Bool) (i : I) :=
  (override i).getD (run (input i))

theorem decision_shared_suffix (run : X → Bool) (input : I → X)
    (override : I → Option Bool) (ids : List I) :
    ids.countP (familyAlternate run input override) ≤
      ids.countP (fun i => run (input i)) + ids.countP (fun i => (override i).isSome) := by
  induction ids with
  | nil => simp
  | cons i xs ih =>
    cases h : override i with
    | none => cases hr : run (input i) <;> simp_all [familyAlternate] <;> omega
    | some v => cases v <;> cases hr : run (input i) <;> simp_all [familyAlternate] <;> omega

/-- One independent hidden offer can preserve a five-hit chosen score while
allowing a sixth comparator success. -/
theorem decision_hidden_offer (i : Fin 116) (unseen : 5 ≤ i.val) :
    let chosen := fun j : Fin 116 => decide (j.val < 5)
    let other := fun j : Fin 116 => chosen j || decide (j = i)
    (∀ j, j ≠ i → other j = chosen j) ∧ other i = true ∧ chosen i = false := by
  simp [Nat.not_lt_of_ge unseen]
  grind

theorem decision_family_price (setup exceptions : Nat) :
    (13+setup+3*exceptions < offerCharge 116 0 ↔ setup+3*exceptions < 348) ∧
    (40*(offerCharge 116 0-(13+setup+3*exceptions)) > 252 ↔ setup+3*exceptions ≤ 341) ∧
    (40*(offerCharge 116 0-(13+setup+3*4)) ≥ 10000 ↔ setup ≤ 86) := by
  unfold offerCharge
  omega

theorem decision_ablation :
    55752-75*2+10 = 55612 ∧ 55612-55500 = 112 ∧ 40*3*116 = 13920 ∧
    55500-40*(348-(86+3*4)) = 45500 ∧ 1820-61+1 = 1760 := by decide

#print axioms decision_path_peak
#print axioms decision_compile_cover
#print axioms decision_count_subset
#print axioms decision_project_loss
#print axioms decision_guard_example
#print axioms decision_projection_limits
#print axioms decision_capacity_limits
#print axioms decision_minimum_roster
#print axioms decision_campaign_tariff
#print axioms decision_shared_suffix
#print axioms decision_class_histogram
#print axioms decision_hidden_offer
#print axioms decision_family_price
#print axioms decision_ablation

#print axioms return_first_wins
#print axioms return_distinct_commute
#print axioms return_schedule
#print axioms return_collection_exact
#print axioms return_unseen
#print axioms return_late_transcript
#print axioms return_observed_sound
#print axioms return_writer_budget
#print axioms return_pull_budget
#print axioms return_ingress_budget
#print axioms return_campaign_prices

#print axioms shard_authority
#print axioms shard_closed
#print axioms shard_spend
#print axioms shard_delivery_count
#print axioms shard_replay_flag
#print axioms shard_merge_exact
#print axioms shard_per_book
#print axioms shard_sensitivity
#print axioms shard_repayment

#print axioms scalar_receipt_query_floor
#print axioms scalar_last_pivot
#print axioms scalar_custody_boundary
#print axioms scalar_separate_ledgers
#print axioms scalar_pin_units
#print axioms scalar_concentrated_min
#print axioms scalar_frontiers
#print axioms scalar_audit_prices
#print axioms summary_original_budget
#print axioms summary_shared_freshness
#print axioms summary_word_verdict
#print axioms summary_count_exact
#print axioms summary_slot_bijection
#print axioms summary_reader_limit
#print axioms summary_joint_warrant
#print axioms summary_concentrated_ledger
#print axioms settlement_post_exact
#print axioms settlement_post_update
#print axioms settlement_guard_index
#print axioms settlement_blind_transcript
#print axioms settlement_blind_floor
#print axioms settlement_blind_frontier
#print axioms settlement_source_frontier
#print axioms settlement_source_quotes
#print axioms settlement_reserved_prefix
#print axioms settlement_reader_frontier
#print axioms settlement_comparison
#print axioms prepaid_possible
#print axioms prepaid_forced_failure
#print axioms prepaid_same_archive
#print axioms prepaid_no_credit
#print axioms prepaid_duplicate
#print axioms prepaid_credit_bound
#print axioms prepaid_reader_capacity
#print axioms prepaid_reader_ledger
#print axioms prepaid_payback
#print axioms prepaid_border
#print axioms offer_archive_fold
#print axioms offer_study_residual
#print axioms offer_expiry_cost
#print axioms offer_pointwise_max
#print axioms offer_score_envelope
#print axioms offer_count_bound
#print axioms offer_counts_attained
#print axioms offer_archive_loss
#print axioms offer_direct_binding
#print axioms offer_budget_frontier
#print axioms offer_expiry_target
#print axioms offer_reuse_frontier
#print axioms offer_expiring_reservations
#print axioms commission_acquisition_loss
#print axioms commission_archive_reuse
#print axioms commission_randomized_pair
#print axioms commission_transport
#print axioms commission_missing
#print axioms commission_stopping
#print axioms commission_false_launch
#print axioms commission_selection_witness
#print axioms commission_paid_looks
#print axioms commission_budget
#print axioms joint_oracle_null
#print axioms joint_cover
#print axioms joint_rate_floor
#print axioms joint_fork_cell
#print axioms joint_direct_cell
#print axioms joint_risk_table
#print axioms joint_product_cap
#print axioms joint_direct_step
#print axioms joint_false_grant
#print axioms joint_first_frame
#print axioms joint_ledger
#print axioms joint_commission
#print axioms routed_capacity
#print axioms routed_short_loss
#print axioms routed_exact_cell
#print axioms routed_fill
#print axioms routed_adverse_completion
#print axioms routed_campaign_loss
#print axioms routed_opposite_worlds
#print axioms routed_rare_positions
#print axioms routed_first_cost
#print axioms routed_clean_bound
#print axioms routed_joint_risk
#print axioms routed_screen_risks
#print axioms routed_screen_rates
#print axioms routed_screen_margin

#print axioms audit_uniform_mass
#print axioms audit_exact_coverage
#print axioms audit_zero_mass
#print axioms audit_reference_bridge
#print axioms audit_short_cold
#print axioms audit_short_pivot
#print axioms audit_long_one_root
#print axioms audit_margin_transport
#print axioms audit_fixed_minima
#print axioms audit_two_looks
#print axioms audit_split_priority
#print axioms audit_purchase_frontier

#print axioms paired_error_balance
#print axioms bounded_ref_projection
#print axioms paired_receipt_rates
#print axioms paired_margin_parity
#print axioms disagreement_only_ambiguity
#print axioms paired_short_reversal
#print axioms paired_defer_floor
#print axioms paired_population_floor
#print axioms paired_panel_separation
#print axioms partial_factual_bounds
#print axioms partial_corners_attained
#print axioms unresolved_polarity_matters
#print axioms cell_error_control
#print axioms binomial_calibration_moment
#print axioms population_defer_floor
#print axioms partial_joint_coverage
#print axioms unread_order
#print axioms one_followup_read
#print axioms partial_keep_guarantee
#print axioms partial_first_reversal
#print axioms long_indistinguishable
#print axioms one_label_panel_ceiling

#print axioms chosen_factorization
#print axioms chosen_order_irrelevant
#print axioms noisy_query_minimum
#print axioms receipt_policy_bound
#print axioms receipt_policy_attains
#print axioms noisy_policy_scale
#print axioms noisy_value_scale
#print axioms noisy_first_fork
#print axioms likelihood_envelope
#print axioms weak_posterior_ceiling
#print axioms weak_history_cap
#print axioms adaptive_wait_envelope
#print axioms weak_wait_step
#print axioms weak_wait_leaf
#print axioms weak_first_action_bound
#print axioms weak_panel_strict_margin
#print axioms shadow_panel_cost

#print axioms external_tail_risk
#print axioms forecast_test_nulls
#print axioms external_family_coverage
#print axioms external_history_witness
#print axioms archive_capital_counts
#print axioms factual_forecast_side
#print axioms joined_counts_exact
#print axioms paired_window_margin
#print axioms qualified_window_purchase
#print axioms before_expiry_floor
#print axioms marginals_hide_purchase
#print axioms forecast_can_lose_before_read
#print axioms value_of_direct_receipt
#print axioms direct_receipt_reverses
#print axioms authorized_direct_dominates
#print axioms authorized_single_probe_dominates
#print axioms forecast_path_budget
#print axioms strict_reuse_cutoff
#print axioms no_reuse_gain
#print axioms deployment_within_cap
#print axioms fully_funded_visits
#print axioms direct_keep_capacity
#print axioms direct_frontier
#print axioms direct_defer_capacity
#print axioms campaign_funded_value
#print axioms no_unconditional_purchase
#print axioms first_paid_reuse
#print axioms constrained_reversal
#print axioms prior_floor
#print axioms reuse_sensitivity
#print axioms selected_history_ambiguous
#print axioms unpaired_overlap_unidentified
#print axioms streaming_band
#print axioms sealed_minimal
#print axioms pending_membership_necessary
#print axioms selected_tail_exact
#print axioms one_tail_risk
#print axioms simultaneous_95
#print axioms chosen_history_coverage
#print axioms chosen_discordance
#print axioms high_beats_low
#print axioms budget_after_history
#print axioms entropy_edges
#print axioms paid_within_cap
#print axioms strict_gain_iff
#print axioms overlap_threshold
#print axioms worth_iff
#print axioms conservative_admission
#print axioms admitted_improves
#print axioms identical_entropy_opposite_choice
end Kontinuum.EntropyBranchGovernor
