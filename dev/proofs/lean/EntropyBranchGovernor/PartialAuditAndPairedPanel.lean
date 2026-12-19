-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
-- Partial Audit & Paired Panel Bounds
import EntropyBranchGovernor.NoisyReceiptPolicy

namespace Kontinuum.EntropyBranchGovernor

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

theorem rate_sandwich {h m H M : Nat} (more : h ≤ H) (less : M ≤ m) :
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
theorem exclude_rate_box {d p k n scale hi miss maxN minK : Nat}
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

theorem paired_cell_slack {d p n k : Nat} (hn : n ≤ 20000000)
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

theorem draw_mono (b g n : Nat) (f h : Nat → Nat)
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


end Kontinuum.EntropyBranchGovernor
