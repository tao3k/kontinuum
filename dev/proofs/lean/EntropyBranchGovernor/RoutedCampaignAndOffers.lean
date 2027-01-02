-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
-- Routed Campaigns, Joint Risk & Aligned Offers
import EntropyBranchGovernor.PartialAuditAndPairedPanel

namespace Kontinuum.EntropyBranchGovernor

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

def jointPeak (f : Nat → Nat) : Nat → Nat
  | 0 => f 0
  | n+1 => max (jointPeak f n) (f (n+1))

theorem jointPeak_ge (f : Nat → Nat) {i n : Nat} (h : i ≤ n) : f i ≤ jointPeak f n := by
  induction n with
  | zero =>
    obtain rfl : i = 0 := by omega
    exact Nat.le_refl _
  | succ n ih =>
    by_cases hn : i ≤ n
    · exact Nat.le_trans (ih hn) (Nat.le_max_left _ _)
    · obtain rfl : i = n+1 := by omega
      exact Nat.le_max_right _ _

def forkPeak (hi : Nat) := jointPeak (fun x => x^4*(9910-x*(1000-hi)/hi)^48) 190
def forkDen := 190^4*9910^48
def rateFloor (lo : Nat) := 475*lo-101000
def directC (t : Nat) := 100*18999999*t
def directPeak (t : Nat) := if t=0 then 1 else jointPeak (fun i =>
  (100-i)^2 * (min (directC t) ((i+1)*1000001*(1729000-t)))^2) 99
def directDen (t : Nat) := if t=0 then 1 else 100^2*(directC t)^2
def riskRows : List (Nat × Nat) :=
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

theorem joint_two_squares {a b c d u v p q : Nat}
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

theorem jointRatioMul {a b c d e f g h : Nat}
    (x : a*d ≤ b*c) (y : e*h ≤ f*g) : (a*e)*(d*h) ≤ (b*f)*(c*g) := by
  simpa only [Nat.mul_assoc,Nat.mul_left_comm,Nat.mul_comm] using Nat.mul_le_mul x y

theorem joint_perm (k n s : Nat) (h : k ≤ n) :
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

def CommissionBlock.auditSum (r : CommissionBlock) := r.a+r.b+r.c
def CommissionBlock.directSum (r : CommissionBlock) := r.x+r.y+r.z
def CommissionBlock.factorSum (r : CommissionBlock) :=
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

theorem commission_sum_le (xs : List Nat) (f g : Nat → Nat) (h : ∀ i, f i ≤ g i) :
    (xs.map f).sum ≤ (xs.map g).sum := by
  induction xs with
  | nil => simp
  | cons x xs ih => exact Nat.add_le_add (h x) ih

theorem commission_scale (xs : List Nat) (f : Nat → Nat) (k : Nat) :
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

def permittedOutcome (r : AlignedOffer) (other : Bool) : Prop :=
  match r.evidence with
  | .unknown => True
  | .impliesChosen => other = true → r.observed = true
  | .veto => other = false

def upperOutcome (r : AlignedOffer) : Bool :=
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

def OfferBlockBounds.sound (b : OfferBlockBounds) :=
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


end Kontinuum.EntropyBranchGovernor
