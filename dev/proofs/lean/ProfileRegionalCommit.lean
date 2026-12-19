-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
namespace Kontinuum.ProfileRegionalCommit

/-- Repeated uses of one finite-choice identity consult the same valuation. -/
inductive Demand where
  | idle
  | read (row : Nat)
  | both (a b : Demand)
  | branch (key : Nat) (yes no : Demand)
  deriving Repr

def Demand.rows (w : Nat → Bool) : Demand → List Nat
  | .idle => []
  | .read r => [r]
  | .both a b => a.rows w ++ b.rows w
  | .branch k a b => if w k then a.rows w else b.rows w

def Demand.keys : Demand → List Nat
  | .idle | .read _ => []
  | .both a b => a.keys ++ b.keys
  | .branch k a b => k :: (a.keys ++ b.keys)

theorem same_projection (d : Demand) (u v : Nat → Bool)
    (agree : ∀ i ∈ d.keys, u i = v i) : d.rows u = d.rows v := by
  induction d with
  | idle => rfl
  | read => rfl
  | both a b ia ib =>
    simp only [Demand.rows]
    rw [ia (fun i hi => agree i (by simp [Demand.keys,hi])),
        ib (fun i hi => agree i (by simp [Demand.keys,hi]))]
  | branch k a b ia ib =>
    simp only [Demand.rows,agree k (by simp [Demand.keys])]
    rw [ia (fun i hi => agree i (by simp [Demand.keys,hi])),
        ib (fun i hi => agree i (by simp [Demand.keys,hi]))]

abbrev Hit := Nat → Nat → Bool
def Covers (hit : Hit) (jobs rows : List Nat) :=
  ∀ r ∈ rows, ∃ j ∈ jobs, hit j r = true
def cost (fee : Nat → Nat) (jobs : List Nat) := (jobs.map fee).sum

/-- Enumerate canonical private portfolios under a strict budget.
    A failing include branch is pruned before it is visited. -/
def cheaper (fee : Nat → Nat) (cap : Nat) : List Nat → List (List Nat)
  | [] => if cap = 0 then [] else [[]]
  | k :: ks => cheaper fee cap ks ++
      (if fee k < cap then (cheaper fee (cap - fee k) ks).map (k :: ·) else [])

theorem cheaper_exact (fee : Nat → Nat) (ks p : List Nat) (cap : Nat) :
    p ∈ cheaper fee cap ks ↔ p.Sublist ks ∧ cost fee p < cap := by
  induction ks generalizing p cap with
  | nil =>
    cases p <;> cases cap <;> simp [cheaper,cost]
  | cons k ks ih =>
    constructor
    · intro h
      rcases List.mem_append.mp h with skip | take
      · obtain ⟨hs,low⟩ := (ih ..).mp skip
        exact ⟨hs.cons k,low⟩
      · by_cases fits : fee k < cap
        · simp only [ite_eq_left fits,List.mem_map] at take
          obtain ⟨tail,mem,rfl⟩ := take
          obtain ⟨hs,low⟩ := (ih ..).mp mem
          refine ⟨hs.cons_cons k,?_⟩
          change fee k + cost fee tail < cap
          omega
        · simp [fits] at take
    · rintro ⟨hs,low⟩
      cases hs with
      | cons _ hs =>
        exact List.mem_append_left _ ((ih ..).mpr ⟨hs,low⟩)
      | cons_cons _ hs =>
        change fee k + cost fee _ < cap at low
        have fits : fee k < cap := by omega
        apply List.mem_append_right
        simp only [ite_eq_left fits,List.mem_map]
        exact ⟨_,(ih ..).mpr ⟨hs,by omega⟩,rfl⟩

def canCover (hit : Hit) (jobs rows : List Nat) :=
  rows.all fun r => jobs.any fun j => hit j r

theorem canCover_spec : canCover hit jobs rows = true ↔ Covers hit jobs rows := by
  simp [canCover,Covers,List.all_eq_true,List.any_eq_true]

/-- Give all listed crossing jobs away. Look for a strictly cheaper private
    portfolio that serves the region in even one possible outcome. -/
def check (fee : Nat → Nat) (hit : Hit) (g : Nat) (privateIds bridge : List Nat)
    (outcomes : List (List Nat)) :=
  let cheap := cheaper fee (fee g) privateIds
  outcomes.all fun rows => cheap.all fun p => !(canCover hit (p ++ bridge) rows)

def Floor (fee : Nat → Nat) (hit : Hit) (g : Nat) (catalog bridge rows : List Nat) :=
  ∀ p, p.Sublist catalog → Covers hit (p ++ bridge) rows → fee g ≤ cost fee p

theorem checker_exact : check fee hit g catalog bridge outcomes = true ↔
    ∀ rows ∈ outcomes, Floor fee hit g catalog bridge rows := by
  constructor
  · intro ok rows hr p sub serves
    apply Nat.le_of_not_gt
    intro low
    have h := List.all_eq_true.mp (List.all_eq_true.mp ok rows hr) p
      ((cheaper_exact ..).mpr ⟨sub,low⟩)
    simp [(canCover_spec).mpr serves] at h
  · intro floors
    apply List.all_eq_true.mpr
    intro rows hr
    apply List.all_eq_true.mpr
    intro p hp
    obtain ⟨sub,low⟩ := (cheaper_exact ..).mp hp
    cases e : canCover hit (p ++ bridge) rows with
    | false => rfl
    | true => exact False.elim ((Nat.not_le_of_gt low) (floors rows hr p sub (canCover_spec.mp e)))

/-- Representatives must cover the support of each admitted valuation.
    Keeping a superset of legal valuations is conservative. -/
theorem projected_floor (d : Demand) (reps : List (Nat → Bool)) (allowed : (Nat → Bool) → Prop)
    (complete : ∀ w, allowed w → ∃ v ∈ reps, ∀ k ∈ d.keys, w k = v k)
    (ok : check fee hit g catalog bridge (reps.map (fun v => d.rows v)) = true)
    (w : Nat → Bool) (hw : allowed w) : Floor fee hit g catalog bridge (d.rows w) := by
  obtain ⟨v,hv,agree⟩ := complete w hw
  rw [same_projection d w v agree]
  exact checker_exact.mp ok _ (List.mem_map.mpr ⟨v,hv,rfl⟩)

theorem empty_exit_blocks (positive : 0 < fee g) : ¬Floor fee hit g catalog bridge [] := by
  intro floor
  have h := floor [] (List.nil_sublist _) (by simp [Covers])
  simp [cost] at h
  omega

theorem fewer_bridges (s : Floor fee hit g catalog big rows) (sub : small ⊆ big) :
    Floor fee hit g catalog small rows := by
  intro p hp covers
  apply s p hp
  intro r hr
  obtain ⟨j,jp,h⟩ := covers r hr
  exact ⟨j,List.mem_append.mpr ((List.mem_append.mp jp).imp_right (fun k => sub k)),h⟩

/-- An intervening purchase can be treated as sunk. The previous price proof
    still applies if every new regional hit was already given away. -/
theorem carry_across_purchase (s : Floor fee hit g catalog bridge rows)
    (contained : ∀ r ∈ rows, ∀ k ∈ gained, hit k r = true → ∃ b ∈ bridge, hit b r = true) :
    Floor fee hit g catalog (gained ++ bridge) rows := by
  intro p hp serves
  apply s p hp
  intro r hr
  obtain ⟨j,hj,yes⟩ := serves r hr
  rcases List.mem_append.mp hj with priv | free
  · exact ⟨j,List.mem_append_left _ priv,yes⟩
  · rcases List.mem_append.mp free with gain | old
    · obtain ⟨b,hb,same⟩ := contained r hr j gain yes
      exact ⟨b,List.mem_append_right _ hb,same⟩
    · exact ⟨j,List.mem_append_right _ old,yes⟩

private theorem member_cost (fee : Nat → Nat) (p : List Nat) (h : a ∈ p) :
    fee a ≤ cost fee p := by
  induction p with
  | nil => simp at h
  | cons k ks ih =>
    rcases List.mem_cons.mp h with rfl | ht
    · exact Nat.le_add_right ..
    · exact Nat.le_trans (ih ht) (Nat.le_add_left ..)

private theorem two_cost (fee : Nat → Nat) (p : List Nat) (ha : a ∈ p) (hb : b ∈ p)
    (diff : a ≠ b) : fee a + fee b ≤ cost fee p := by
  induction p with
  | nil => simp at ha
  | cons k ks ih =>
    change fee a + fee b ≤ fee k + cost fee ks
    rcases List.mem_cons.mp ha with rfl | tailA
    · exact Nat.add_le_add_left (member_cost fee ks ((List.mem_cons.mp hb).resolve_left (Ne.symm diff))) _
    rcases List.mem_cons.mp hb with rfl | tailB
    · have := member_cost fee ks tailA; omega
    · exact Nat.le_trans (ih tailA tailB) (Nat.le_add_left ..)

/-- Two indexed rows can certify a floor without enumerating private portfolios.
    Every alternative is checked, including private jobs serving both rows. -/
theorem two_row_certificate (ha : a ∈ rows) (hb : b ∈ rows)
    (exposed : ∀ j ∈ bridge, hit j a ≠ true ∧ hit j b ≠ true)
    (prices : ∀ j ∈ catalog, (hit j a = true → u ≤ fee j) ∧
      (hit j b = true → v ≤ fee j) ∧ (hit j a = true → hit j b = true → u+v ≤ fee j))
    (pays : fee g ≤ u + v) : Floor fee hit g catalog bridge rows := by
  intro p sub covers
  obtain ⟨i,hi,yes⟩ := covers a ha
  obtain ⟨k,hk,yes'⟩ := covers b hb
  have ip := (List.mem_append.mp hi).resolve_right (fun h => (exposed i h).1 yes)
  have kp := (List.mem_append.mp hk).resolve_right (fun h => (exposed k h).2 yes')
  have pi := prices i (sub.subset ip)
  have pk := prices k (sub.subset kp)
  by_cases eq : i = k
  · exact Nat.le_trans pays (Nat.le_trans (pi.2.2 yes (eq ▸ yes')) (member_cost fee p ip))
  · exact Nat.le_trans pays (Nat.le_trans (Nat.add_le_add (pi.1 yes) (pk.2.1 yes'))
      (two_cost fee p ip kp eq))

/-- Any complete no-g plan is partitioned into regional private purchases p
    and surviving purchases kept (including every outside or crossing job).
    The hypotheses are checked incidence facts of the governed catalog. -/
theorem exchange_at_floor {threshold : Nat}
    (floor : ∀ p : List Nat, p.Sublist catalog → Covers hit (p ++ bridge) inside → threshold ≤ cost fee p)
    (sub : p.Sublist catalog) (regional : Covers hit [g] inside)
    (allRows : Covers hit (p ++ kept) (inside ++ outside))
    (crossing : ∀ r ∈ inside, ∀ j ∈ kept, hit j r = true → j ∈ bridge)
    (isolated : ∀ r ∈ outside, ∀ j ∈ p, hit j r ≠ true) :
    Covers hit (g :: kept) (inside ++ outside) ∧ cost fee (g :: kept) ≤ cost fee (p ++ kept) + (fee g - threshold) := by
  have localFloor : threshold ≤ cost fee p := by
    apply floor p sub
    intro r hr
    obtain ⟨j,hj,yes⟩ := allRows r (List.mem_append_left _ hr)
    rcases List.mem_append.mp hj with priv | cross
    · exact ⟨j,List.mem_append_left _ priv,yes⟩
    · exact ⟨j,List.mem_append_right _ (crossing r hr j cross yes),yes⟩
  constructor
  · intro r hr
    rcases List.mem_append.mp hr with ins | out
    · obtain ⟨j,jg,yes⟩ := regional r ins
      simp at jg
      exact ⟨g,List.mem_cons_self, jg ▸ yes⟩
    · obtain ⟨j,hj,yes⟩ := allRows r (List.mem_append_right _ out)
      exact ⟨j,List.mem_cons_of_mem _ ((List.mem_append.mp hj).resolve_left
        (fun priv => isolated r out j priv yes)),yes⟩
  · simp only [cost,List.map_cons,List.sum_cons,List.map_append,List.sum_append] at localFloor ⊢
    omega

theorem exchange (floor : Floor fee hit g catalog bridge inside)
    (sub : p.Sublist catalog) (regional : Covers hit [g] inside)
    (allRows : Covers hit (p ++ kept) (inside ++ outside))
    (crossing : ∀ r ∈ inside, ∀ j ∈ kept, hit j r = true → j ∈ bridge)
    (isolated : ∀ r ∈ outside, ∀ j ∈ p, hit j r ≠ true) :
    Covers hit (g :: kept) (inside ++ outside) ∧ cost fee (g :: kept) ≤ cost fee (p ++ kept) := by
  simpa using exchange_at_floor (threshold := fee g) floor sub regional allRows crossing isolated

def touches (hit : Hit) (j : Nat) (rows : List Nat) := rows.any (hit j)

def crossingJobs (hit : Hit) (jobs zone possibleOutside : List Nat) :=
  jobs.filter fun j => touches hit j zone && touches hit j possibleOutside

def removable (hit : Hit) (paid possibleOutside : List Nat) (j : Nat) :=
  !(paid.contains j || touches hit j possibleOutside)

/-- Derive both frame conditions from the incidence graph. Retained purchases
    include all sunk work. The possible exterior bounds every future addition. -/
theorem indexed_exchange (hit : Hit) (fee : Nat → Nat) (g : Nat)
    (jobs paid zone possibleOutside inside outside alt : List Nat)
    (listed : alt.Sublist jobs) (insideBound : inside ⊆ zone) (outsideBound : outside ⊆ possibleOutside)
    (paidFor : paid ⊆ alt) (regional : Covers hit [g] zone)
    (covers : Covers hit alt (inside ++ outside))
    (floor : Floor fee hit g (jobs.filter (removable hit paid possibleOutside))
      (paid ++ crossingJobs hit jobs zone possibleOutside) inside) :
    ∃ q, Covers hit q (inside ++ outside) ∧ (g :: paid) ⊆ q ∧ cost fee q ≤ cost fee alt := by
  let dropJob := removable hit paid possibleOutside
  let p := alt.filter dropJob
  let keep := alt.filter (fun j => !(dropJob j))
  have perm : (p ++ keep).Perm alt := List.filter_append_perm _ _
  have old : Covers hit (p ++ keep) (inside ++ outside) := by
    intro r hr
    obtain ⟨j,hj,h⟩ := covers r hr
    exact ⟨j,perm.mem_iff.mpr hj,h⟩
  obtain ⟨ok,bound⟩ := exchange floor (listed.filter dropJob) (fun r hr => regional r (insideBound hr)) old
    (kept := keep) (outside := outside) (by
      intro r hr j hj h
      obtain ⟨ha,hk⟩ := List.mem_filter.mp hj
      by_cases pre : j ∈ paid
      · exact List.mem_append_left _ pre
      · have outer : touches hit j possibleOutside = true := by simpa [dropJob,removable,pre] using hk
        have inner : touches hit j zone = true := List.any_eq_true.mpr ⟨r,insideBound hr,h⟩
        exact List.mem_append_right _ (List.mem_filter.mpr ⟨listed.subset ha,by simp [inner,outer]⟩)) (by
      intro r hr j hj yes
      have outer : touches hit j possibleOutside = true := List.any_eq_true.mpr ⟨r,outsideBound hr,yes⟩
      have h := (List.mem_filter.mp hj).2
      simp [dropJob,removable,outer] at h)
  refine ⟨g :: keep,ok,?_,?_⟩
  · intro j hj
    rcases List.mem_cons.mp hj with rfl | hp
    · exact List.mem_cons_self
    · exact List.mem_cons_of_mem _ (List.mem_filter.mpr ⟨paidFor hp,by simp [dropJob,removable,hp]⟩)
  · have eq : cost fee (p ++ keep) = cost fee alt := (perm.map fee).sum_nat
    exact eq ▸ bound

theorem preserves_optimum (floor : Floor fee hit g catalog bridge inside)
    (sub : p.Sublist catalog) (regional : Covers hit [g] inside)
    (covers : Covers hit (p ++ kept) (inside ++ outside))
    (crossing : ∀ r ∈ inside, ∀ j ∈ kept, hit j r = true → j ∈ bridge)
    (isolated : ∀ r ∈ outside, ∀ j ∈ p, hit j r ≠ true)
    (optimal : ∀ q, Covers hit q (inside ++ outside) → cost fee (p ++ kept) ≤ cost fee q) :
    Covers hit (g :: kept) (inside ++ outside) ∧ cost fee (g :: kept) = cost fee (p ++ kept) := by
  obtain ⟨ok,le⟩ := exchange floor sub regional covers crossing isolated
  exact ⟨ok,Nat.le_antisymm le (optimal _ ok)⟩

/-- An exchange must retain all outstanding irrevocable purchases.
    Conditioning the second exchange on the first produces one joint optimum. -/
def Extend (feasible : List Nat → Prop) (fee : Nat → Nat) (paid : List Nat) (g : Nat) :=
  ∀ p, feasible p → paid ⊆ p → ∃ q, feasible q ∧ (g :: paid) ⊆ q ∧ cost fee q ≤ cost fee p

theorem serial_extensions (first : Extend feasible fee paid g)
    (second : Extend feasible fee (g :: paid) h)
    (ok : feasible p) (installed : paid ⊆ p)
    (optimal : ∀ q, feasible q → paid ⊆ q → cost fee p ≤ cost fee q) :
    ∃ q, feasible q ∧ (h :: g :: paid) ⊆ q ∧ cost fee q = cost fee p := by
  obtain ⟨u,hu,bu,le⟩ := first p ok installed
  obtain ⟨v,hv,bv,le'⟩ := second u hu bu
  exact ⟨v,hv,bv,Nat.le_antisymm (Nat.le_trans le' le)
    (optimal v hv (fun _ hx => bv (List.mem_cons_of_mem _ (List.mem_cons_of_mem _ hx))))⟩

/-- Failure of the exact local test exhibits a loss at a pinned boundary.
    Whether an actual exterior can force that boundary is a separate question. -/
theorem pinned_loss (bad : ¬Floor fee hit g catalog bridge rows) :
    ∃ p, p.Sublist catalog ∧ Covers hit (p ++ bridge) rows ∧
      cost fee (p ++ bridge) < cost fee (g :: bridge) := by
  classical
  apply Classical.byContradiction
  intro absent
  apply bad
  intro p hs hc
  apply Nat.le_of_not_gt
  intro cheap
  exact absent ⟨p,hs,hc,by simpa [cost] using Nat.add_lt_add_right cheap (cost fee bridge)⟩

def left := Demand.branch 0 (.both (.read 0) (.read 1)) (.read 2)
def right := Demand.branch 0 (.read 3) (.both (.read 4) (.read 5))
def region := Demand.both left right
def outcomes := [region.rows (fun _ => true), region.rows (fun _ => false)]
def catalog := List.range 6
def hit (j r : Nat) : Bool := if j == 6 then r < 6 else if j == 7 then
    r == 1 || r == 2 || r == 8 else j == r
def fees (shared j : Nat) := if j == 6 then shared else if j == 7 then 3 else 2

theorem example_cuts :
    outcomes = [[0,1,3],[2,4,5]] ∧
    check (fees 4) hit 6 catalog [7] outcomes = true ∧
    check (fees 5) hit 6 catalog [7] outcomes = false ∧
    check (fees 5) hit 6 catalog [] outcomes = true ∧
    check (fees 4) hit 6 catalog [7] ([] :: outcomes) = false := by decide

/-- The regional bid does not change the tariff of any private competitor. -/
theorem exact_bid (bid : Nat) : check (fees bid) hit 6 catalog [7] outcomes = true ↔ bid ≤ 4 := by
  have stable (p : List Nat) (sub : p.Sublist catalog) : cost (fees bid) p = cost (fees 4) p := by
    unfold cost
    congr 1
    apply List.map_congr_left
    intro j hj
    have h := List.mem_range.mp (sub.subset hj)
    simp [fees,show j ≠ 6 by omega]
  constructor
  · intro passed
    have floor := checker_exact.mp passed [0,1,3] (by decide)
    have sub : [0,3].Sublist catalog := by decide
    have yes : Covers hit ([0,3] ++ [7]) [0,1,3] := canCover_spec.mp (by decide)
    have upper := floor [0,3] sub yes
    simpa [fees,cost] using upper
  · intro fits
    apply checker_exact.mpr
    intro rows hr p hs hc
    have floor := checker_exact.mp example_cuts.2.1 rows hr p hs hc
    rw [stable p hs]
    exact Nat.le_trans fits floor

theorem fixture_scans : (cheaper (fees 4) 4 catalog).length = 7 ∧
    (cheaper (fees 5) 5 catalog).length = 22 := by decide

/-- On this trace a private-only baseline already enjoys independently bought
    bridges. H includes the cost of obtaining, checking and maintaining proof. -/
theorem pays (noBridge withBridge overhead : Nat) :
    4*(noBridge+withBridge)+overhead < 6*noBridge+4*withBridge ↔
    overhead < 2*noBridge := by omega
end Kontinuum.ProfileRegionalCommit
