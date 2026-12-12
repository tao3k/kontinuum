-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

namespace Kontinuum.ProfileDemandRepair

/-- One current, authorized demand. The proposer orders the eligible repairs.
    The owner supplies the membership and costs, including a private fallback. -/
structure Menu where
  first : Nat
  rest : List Nat
  deriving Repr

def Menu.ids (m : Menu) := m.first :: m.rest

def best (cost : Nat → Nat) (a : Nat) : List Nat → Nat
  | [] => a
  | b :: bs => best cost (if cost b < cost a then b else a) bs

theorem best_spec (c : Nat → Nat) (a : Nat) (bs : List Nat) :
    best c a bs ∈ a :: bs ∧ ∀ i ∈ a :: bs, c (best c a bs) ≤ c i := by
  induction bs generalizing a with
  | nil => simp [best]
  | cons b bs ih =>
    let k := if c b < c a then b else a
    obtain ⟨mem,low⟩ := ih k
    have both : c k ≤ c a ∧ c k ≤ c b := by dsimp [k]; split <;> omega
    have head := low k List.mem_cons_self
    change best c k bs ∈ _ ∧ _
    constructor
    · rcases List.mem_cons.mp mem with eq | h
      · rw [eq]; dsimp [k]; split <;> simp
      · simp [h]
    · intro i hi
      rcases List.mem_cons.mp hi with rfl | hi
      · exact Nat.le_trans head both.1
      rcases List.mem_cons.mp hi with rfl | hi
      · exact Nat.le_trans head both.2
      · exact low i (List.mem_cons_of_mem _ hi)

def residual (c : Nat → Nat) (m : Menu) (d i : Nat) :=
  if i ∈ m.ids then c i - d else c i

/-- Only the current demand is inspected. Each id is purchased once per epoch.
    Residual prices are accounting credits. Actual purchases pay original prices. -/
def buy (owned : List Nat) (c : Nat → Nat) : List Menu → List Nat
  | [] => []
  | m :: ms =>
    if m.ids.any (fun i => owned.contains i) then buy owned c ms
    else
      let k := best c m.first m.rest
      k :: buy (k :: owned) (residual c m (c k)) ms

def Covers (p : List Nat) (ms : List Menu) :=
  ∀ m ∈ ms, ∃ i ∈ m.ids, i ∈ p

theorem serves (ms : List Menu) (p : List Nat) (c : Nat → Nat) :
    Covers (p ++ buy p c ms) ms ∧ (buy p c ms).Nodup ∧
      ∀ i ∈ buy p c ms, i ∉ p := by
  induction ms generalizing p c with
  | nil => simp [buy, Covers]
  | cons m ms ih =>
    simp only [buy]
    split
    next h =>
      obtain ⟨cover,distinct,fresh⟩ := ih p c
      refine ⟨?_,distinct,fresh⟩
      intro r hr
      rcases List.mem_cons.mp hr with rfl | later
      · obtain ⟨i,hi,owned⟩ := List.any_eq_true.mp h
        exact ⟨i,hi,List.mem_append_left _ (by simpa using owned)⟩
      · exact cover r later
    next h =>
      let k := best c m.first m.rest
      let tail := buy (k :: p) (residual c m (c k)) ms
      obtain ⟨cover,distinct,fresh⟩ := ih (k :: p) (residual c m (c k))
      have kin : k ∈ m.ids := (best_spec ..).1
      have newKey : k ∉ p := fun hp => h (List.any_eq_true.mpr ⟨k,kin,by simpa using hp⟩)
      change Covers (p ++ k :: tail) (m :: ms) ∧ (k :: tail).Nodup ∧ _
      refine ⟨?_,List.nodup_cons.mpr ⟨fun hk => fresh k hk List.mem_cons_self,distinct⟩,?_⟩
      · intro r hr
        rcases List.mem_cons.mp hr with rfl | later
        · exact ⟨k,kin,by simp⟩
        · obtain ⟨i,hi,hp⟩ := cover r later
          exact ⟨i,hi,by simp_all [tail,or_left_comm,or_comm]⟩
      · intro i hi
        rcases List.mem_cons.mp hi with rfl | ht
        · exact newKey
        · exact fun hp => fresh i ht (List.mem_cons_of_mem _ hp)

def bill (p : List Nat) (c : Nat → Nat) := (p.map c).sum
def overlap (p : List Nat) (m : Menu) := p.filter (fun i => decide (i ∈ m.ids))

private theorem debit (p : List Nat) (m : Menu) (c : Nat → Nat) (d : Nat)
    (low : ∀ i ∈ m.ids, d ≤ c i) :
    bill p c = bill p (residual c m d) + (overlap p m).length * d := by
  induction p with
  | nil => simp [bill,overlap]
  | cons i p ih =>
    by_cases hi : i ∈ m.ids <;>
      simp [overlap,bill,residual,hi,Nat.add_mul] at ih ⊢
    · have := low i hi; omega
    · omega

/-- Online weighted cover against EVERY feasible offline purchase, for arbitrary
    demand order and arbitrary advice on ties. f counts eligible alternatives
    per demand, independently of how many consumers one repair can serve. -/
theorem online_bound (ms : List Menu) (p alt : List Nat) (c : Nat → Nat) (f : Nat)
    (width : ∀ m ∈ ms, m.ids.length ≤ f) (valid : Covers alt ms) :
    bill (buy p c ms) c ≤ f * bill alt c := by
  induction ms generalizing p c with
  | nil => simp [buy,bill]
  | cons m ms ih =>
    have w := width m List.mem_cons_self
    have wt := fun r (h : r ∈ ms) => width r (List.mem_cons_of_mem _ h)
    have vt : Covers alt ms := fun r h => valid r (List.mem_cons_of_mem _ h)
    simp only [buy]
    split
    next => exact ih p c wt vt
    next miss =>
      let k := best c m.first m.rest
      let next := residual c m (c k)
      let tail := buy (k :: p) next ms
      let out := k :: tail
      obtain ⟨kin,low⟩ := best_spec c m.first m.rest
      have zero : next k = 0 := by simp [next,residual,k,Menu.ids,kin]
      have rem := ih (k :: p) next wt vt
      have outRem : bill out next ≤ f * bill alt next := by simpa [out,tail,bill,zero] using rem
      have distinct : out.Nodup := by
        have h := (serves (m :: ms) p c).2.1
        simpa only [buy,ite_eq_right miss] using h
      have sub : overlap out m ⊆ m.ids := fun i h => of_decide_eq_true (List.mem_filter.mp h).2
      have size := Nat.le_trans ((List.filter_sublist (l := out)).nodup distinct |>.length_le_of_subset sub) w
      obtain ⟨a,ha,member⟩ := valid m List.mem_cons_self
      have present : a ∈ overlap alt m := List.mem_filter.mpr ⟨member,by simp [ha]⟩
      have nz : 1 ≤ (overlap alt m).length := by
        cases eq : overlap alt m with
        | nil => simp [eq] at present
        | cons => simp
      have offlineCharge := Nat.mul_le_mul_right (c k) nz
      simp only [Nat.one_mul] at offlineCharge
      have off := debit alt m c (c k) low
      have afford : bill alt next + c k ≤ bill alt c := by dsimp [next]; omega
      calc
        bill out c = bill out next + (overlap out m).length * c k := debit out m c (c k) low
        _ ≤ f * bill alt next + f * c k := Nat.add_le_add outRem (Nat.mul_le_mul_right _ size)
        _ = f * (bill alt next + c k) := (Nat.mul_add ..).symm
        _ ≤ f * bill alt c := Nat.mul_le_mul_left _ afford

/-- A single representative per repair must work in every admissible menu.
    Allowing a different replacement at each call can destroy sharing. -/
theorem dominated_menu_bound (ms : List Menu) (reduce : Menu → Menu) (rep : Nat → Nat)
    (c : Nat → Nat) (alt : List Nat) (f : Nat) (original : Covers alt ms)
    (kept : ∀ m ∈ ms, (reduce m).ids ⊆ m.ids)
    (simulates : ∀ m ∈ ms, ∀ i ∈ m.ids, rep i ∈ (reduce m).ids)
    (cheaper : ∀ i, c (rep i) ≤ c i)
    (width : ∀ m ∈ ms, (reduce m).ids.length ≤ f) :
    let picks := buy [] c (ms.map reduce)
    Covers picks ms ∧ bill picks c ≤ f * bill alt c := by
  have rc : Covers (alt.map rep) (ms.map reduce) := by
    intro row hr
    obtain ⟨m,hm,rfl⟩ := List.mem_map.mp hr
    obtain ⟨i,hi,ha⟩ := original m hm
    exact ⟨rep i,simulates m hm i hi,List.mem_map.mpr ⟨i,ha,rfl⟩⟩
  have cheap (xs : List Nat) : bill (xs.map rep) c ≤ bill xs c := by
    induction xs with
    | nil => simp [bill]
    | cons i xs ih => exact Nat.add_le_add (cheaper i) ih
  constructor
  · intro m hm
    obtain ⟨i,hi,used⟩ := (serves (ms.map reduce) [] c).1 (reduce m) (List.mem_map.mpr ⟨m,hm,rfl⟩)
    exact ⟨i,kept m hm hi,by simpa using used⟩
  · apply Nat.le_trans (online_bound _ [] _ _ f ?_ rc) (Nat.mul_le_mul_left f (cheap alt))
    intro row hr
    obtain ⟨m,hm,rfl⟩ := List.mem_map.mp hr
    exact width m hm

/-- A carry comes from a checked effect-preservation proof at publication.
    A coverage gap advances the authoritative family generation. -/
inductive History (holds : W → Nat → Prop) : Nat → W → Nat → W → Prop where
  | start : History holds g w g w
  | carry : History holds g w h v → (∀ i, holds v i → holds v' i) → History holds g w h v'
  | invalidate : History holds g w h v → History holds g w (h+1) v'

theorem generation_mono (h : History holds g w t v) : g ≤ t := by
  induction h with
  | start => omega
  | carry _ _ ih => exact ih
  | invalidate _ ih => omega

theorem current_generation_sound (h : History holds g w t v) (same : g = t)
    (checked : holds w i) : holds v i := by
  induction h with
  | start => exact checked
  | carry _ keep ih => exact keep i (ih same)
  | invalidate prev _ => have := generation_mono prev; omega

/-- Three menus encode the same arrived requests under two different forecasts. -/
def broadFirst : List Menu := [⟨2,[1,0]⟩,⟨2,[1]⟩,⟨2,[]⟩]
def narrowFirst : List Menu := [⟨0,[1,2]⟩,⟨1,[2]⟩,⟨2,[]⟩]
example : buy [] (fun _ => 1) broadFirst = [2] ∧
    buy [] (fun _ => 1) narrowFirst = [0,1,2] := by decide

/-- Two observable continuations of the same first row. Prices come from
    actual online purchases, with the model and checking fee charged separately. -/
def privateBroadFirst : List Menu := [⟨2,[1,0]⟩,⟨0,[]⟩]
def privateNarrowFirst : List Menu := [⟨0,[1,2]⟩,⟨0,[]⟩]
def unitBill (rows : List Menu) := bill (buy [] (fun _ => 1) rows) (fun _ => 1)

theorem ranking_pays (sharedEpisodes privateEpisodes proposalFee : Nat) :
    sharedEpisodes * unitBill broadFirst + privateEpisodes * unitBill privateBroadFirst + proposalFee <
    sharedEpisodes * unitBill narrowFirst + privateEpisodes * unitBill privateNarrowFirst ↔
    privateEpisodes + proposalFee < 2 * sharedEpisodes := by
  have a : unitBill broadFirst = 1 := by decide
  have b : unitBill narrowFirst = 3 := by decide
  have c : unitBill privateBroadFirst = 2 := by decide
  have d : unitBill privateNarrowFirst = 1 := by decide
  rw [a,b,c,d]; omega

/-- On a single demand a proposer allowed to bypass residual prices has
    unbounded overhead, even at width two. -/
theorem blind_advice (premium : Nat) :
    let c := fun i : Nat => if i = 0 then 1 else premium + 2
    let ms : List Menu := [⟨1,[0]⟩]
    Covers [1] ms ∧ Covers [0] ms ∧ bill [1] c > (premium + 1) * bill (buy [] c ms) c := by
  simp [Covers, Menu.ids, bill, buy, best]

/-- Shared repair 0 costs ten. Each private job costs two. The common id wins
    ties. These are witness-work units for the actually awakened readers. -/
def families (n : Nat) := (List.range n).map fun i => Menu.mk 0 [i+1]
def fee (i : Nat) := if i = 0 then 10 else 2
theorem common_covers (n : Nat) : Covers [0] (families n) := by
  intro m hm
  obtain ⟨i,_,rfl⟩ := List.mem_map.mp hm
  exact ⟨0,by simp [Menu.ids],by simp⟩

theorem sparse_and_hot :
    bill (buy [] fee (families 0)) fee = 0 ∧
    bill (buy [] fee (families 2)) fee = 4 ∧
    bill (buy [] fee (families 64)) fee = 18 ∧
    Covers [0] (families 64) :=
  ⟨by decide,by decide,by decide,common_covers _⟩

private theorem in_bill (a : Nat) (xs : List Nat) (c : Nat → Nat) (h : a ∈ xs) :
    c a ≤ bill xs c := by
  induction xs with
  | nil => simp at h
  | cons i xs ih =>
    rcases List.mem_cons.mp h with rfl | tail
    · exact Nat.le_add_right ..
    · exact Nat.le_trans (ih tail) (Nat.le_add_left ..)

/-- The firm demand is known before the first purchase. A covering shared job
    with a certified price floor on that demand stays optimal under ANY future
    extension that it serves. The continuation owner supplies firm membership. -/
theorem firm_commit (firm later : List Menu) (k : Nat) (c : Nat → Nat)
    (all : Covers [k] (firm ++ later))
    (floor : ∀ xs, Covers xs firm → c k ≤ bill xs c) :
    Covers [k] (firm ++ later) ∧ ∀ alt, Covers alt (firm ++ later) → bill [k] c ≤ bill alt c := by
  refine ⟨all,fun alt h => ?_⟩
  simpa [bill] using floor alt (fun m hm => h m (List.mem_append_left _ hm))

theorem family_floor (n : Nat) (alt : List Nat) (valid : Covers alt (families n)) :
    min 10 (2*n) ≤ bill alt fee := by
  by_cases shared : 0 ∈ alt
  · exact Nat.le_trans (Nat.min_le_left ..) (in_bill 0 alt fee shared)
  · have required : (List.range n).map Nat.succ ⊆ alt := by
      intro k hk
      obtain ⟨i,hi,rfl⟩ := List.mem_map.mp hk
      obtain ⟨a,ha,used⟩ := valid ⟨0,[i+1]⟩ (List.mem_map.mpr ⟨i,hi,rfl⟩)
      simp [Menu.ids] at ha
      rcases ha with rfl | rfl
      · contradiction
      · exact used
    have distinct : ((List.range n).map Nat.succ).Nodup :=
      List.nodup_range.map Nat.succ (fun _ _ h eq => h (Nat.succ.inj eq))
    have bound := distinct.length_le_of_subset required
    simp at bound
    have price (xs : List Nat) (h : 0 ∉ xs) : bill xs fee = 2 * xs.length := by
      induction xs with
      | nil => simp [bill]
      | cons a xs ih =>
        simp at h
        have hh : a ≠ 0 := Ne.symm h.1
        change fee a + bill xs fee = _
        simp [fee,hh,ih h.2,Nat.mul_add]; omega
    rw [price alt shared]
    exact Nat.le_trans (Nat.min_le_right ..) (Nat.mul_le_mul_left _ bound)

theorem five_firm_optimal (later : List Menu) (covered : Covers [0] later) :
    Covers [0] (families 5 ++ later) ∧ ∀ alt, Covers alt (families 5 ++ later) →
      bill [0] fee ≤ bill alt fee := by
  apply firm_commit
  · intro m hm
    rcases List.mem_append.mp hm with now | future
    · exact common_covers 5 m now
    · exact covered m future
  · intro xs valid
    exact family_floor 5 xs valid

/-- All differential overhead, including discovery and validation, is billed.
    Both policies pay the same downstream service bill. -/
theorem sparse_break_even (common lazyOverhead eagerOverhead : Nat) :
    common + lazyOverhead + bill (buy [] fee (families 2)) fee <
    common + eagerOverhead + 64*2 ↔ lazyOverhead < eagerOverhead + 124 := by
  rw [sparse_and_hot.2.1]; omega

/-- Dropping a common unit-price job in favor of a different private job per
    row can raise the offline optimum even for two requests. -/
example : Covers [0] (families 2) ∧
    ¬ ∃ i, Covers [i] [⟨1,[]⟩,⟨2,[]⟩] := by
  constructor
  · exact common_covers _
  · rintro ⟨i,h⟩
    have a := h ⟨1,[]⟩ (by simp)
    have b := h ⟨2,[]⟩ (by simp)
    simp [Menu.ids] at a b
    omega

end Kontinuum.ProfileDemandRepair
