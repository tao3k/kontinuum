-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
-- Noisy Receipt Policy & WaitTree Bounds
import EntropyBranchGovernor.EntropyGateAndLedger

namespace Kontinuum.EntropyBranchGovernor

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

theorem capital_bound (d p u v threshold n c : Nat) :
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

theorem folded_max (xs : List Nat) (z : Nat) :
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

theorem max_from_menu (xs : List Nat) (z : Nat) :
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

theorem scale_times (k : Nat) (m l : TypeMass) :
    (m.scale k).times l = (m.times l).scale k := by
  simp [TypeMass.times,TypeMass.scale,Nat.mul_assoc]

theorem scale_total (k : Nat) (m : TypeMass) : (m.scale k).total = k*m.total := by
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


end Kontinuum.EntropyBranchGovernor
