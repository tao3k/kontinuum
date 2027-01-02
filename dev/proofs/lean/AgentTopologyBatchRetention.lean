-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import AgentTopologyRetention
import Std.Data.HashMap.Lemmas

namespace Kontinuum.AgentTopologyBatchRetention
open AgentTopologyRetention

/-- IDs are interned, exact projection bindings inside a single immutable
    Org context revision and allowed sharing domain. Direct lookups have
    the same value for all grants admitting this projection. -/
def visible (ordered : List Nat) (allow : Nat → Bool) := ordered.filter allow
def demanded [DecidableEq P] (views : List (List P)) := views.flatten.eraseDups

theorem governed_union (ordered : List Nat) (grants : List (Nat → Bool)) (p : Nat) :
    p ∈ demanded (grants.map (visible ordered)) ↔
      p ∈ ordered ∧ ∃ g ∈ grants, g p = true := by
  simp only [demanded, List.mem_eraseDups, List.mem_flatten, List.mem_map, visible]
  constructor
  · rintro ⟨_, ⟨g,hg,rfl⟩, hp⟩
    exact ⟨(List.mem_filter.mp hp).1,g,hg,(List.mem_filter.mp hp).2⟩
  · rintro ⟨hp,g,hg,allowed⟩
    exact ⟨ordered.filter g,⟨g,hg,rfl⟩,List.mem_filter.mpr ⟨hp,allowed⟩⟩

theorem peer_order (views other : List (List Nat)) (same : views.Perm other) (k : Nat) :
    k ∈ demanded views ↔ k ∈ demanded other := by
  simp only [demanded,List.mem_eraseDups,List.mem_flatten]
  exact ⟨fun ⟨v,h,hk⟩ => ⟨v,same.mem_iff.mp h,hk⟩, fun ⟨v,h,hk⟩ => ⟨v,same.mem_iff.mpr h,hk⟩⟩

/-- One counter per materialized projection binding. A peer contributes at
    most once even if its logical view repeats an occurrence. -/
def subscribers (peers : List (Nat → Bool)) (p : Nat) :=
  (peers.filter (fun g => g p)).length

def reviseCount (n : Nat) (old fresh : Bool) :=
  if old == fresh then n else if fresh then n+1 else n-1

theorem revise_one_peer (left right : List (Nat → Bool)) (old fresh : Nat → Bool) (p : Nat) :
    reviseCount (subscribers (left ++ old::right) p) (old p) (fresh p) =
      subscribers (left ++ fresh::right) p := by
  cases h : old p <;> cases j : fresh p <;> simp [subscribers,reviseCount,h,j] <;> omega

/-- An explicit source-owned add/remove delta (removal wins on overlap).
    Duplicate edits and unrequested objects do not create extra subscribers. -/
def editGrant (g : Nat → Bool) (add drop : List Nat) (p : Nat) :=
  (g p || add.contains p) && !drop.contains p

theorem untouched_count (g requested : Nat → Bool) (add drop : List Nat) (p n : Nat)
    (a : p ∉ add) (d : p ∉ drop) :
    reviseCount n (requested p && g p) (requested p && editGrant g add drop p) = n := by
  simp [editGrant,reviseCount,a,d]

theorem last_subscriber (left right : List (Nat → Bool)) (old fresh : Nat → Bool)
    (p : Nat) (gone : fresh p = false) :
    reviseCount (subscribers (left ++ old::right) p) (old p) (fresh p) = 0 ↔
      subscribers (left ++ right) p = 0 := by
  rw [revise_one_peer]
  simp [subscribers,gone]

def produce (fetch : Nat → V) : List Nat → Std.HashMap Nat V
  | [] => {}
  | k::ks => (produce fetch ks).insert k (fetch k)

private theorem found (fetch : Nat → V) (ks : List Nat) (k : Nat) (mem : k ∈ ks) :
    (produce fetch ks)[k]? = some (fetch k) := by
  induction ks with
  | nil => cases mem
  | cons j js ih =>
    by_cases hit : j=k
    · subst j; simp [produce]
    · simp [produce, Std.HashMap.getElem?_insert, hit, ih ((List.mem_cons.mp mem).resolve_left (Ne.symm hit))]

/-- The trusted owner builds one value per distinct demanded ID. Delivery
    gathers against the recipient's view, preserving order and multiplicity. -/
theorem gather_exact (fetch : Nat → V) (views : List (List Nat)) (v : List Nat) (mv : v ∈ views) :
    v.map (fun k => (produce fetch (demanded views))[k]?) = v.map (some ∘ fetch) := by
  apply List.map_congr_left
  intro k hk
  exact found _ _ _ (List.mem_eraseDups.mpr (List.mem_flatten.mpr ⟨v,mv,hk⟩))

theorem hidden_change (ordered : List Nat) (g : Nat → Bool) (a b : Nat → V)
    (same : ∀ k ∈ ordered, g k = true → a k = b k) :
    (visible ordered g).map a = (visible ordered g).map b := by
  exact List.map_congr_left (fun k hk => same k (List.mem_filter.mp hk).1 (List.mem_filter.mp hk).2)

/-- Policy is applied to element candidates before producing numerical
    addresses. Different scopes may have different guaranteed prefix floors. -/
structure ReadFloor where
  pending : PendingRead (List Nat)
  allow : Nat → Bool
  pages : List Nat → List Nat
  depth : Nat

def route (s : ReadFloor) (candidates : List Nat) := s.pages (visible candidates s.allow)
def required (s : ReadFloor) := cover ((alternatives s.pending).map (route s)) s.depth
def joint (held : List Nat) (scopes : List ReadFloor) := (held ++ scopes.flatMap required).eraseDups

theorem all_floors (held pool : List Nat) (scopes : List ReadFloor) :
    joint held scopes ⊆ pool ↔ held ⊆ pool ∧ ∀ s ∈ scopes, ∀ replies,
      (route s (resolve s.pending replies)).take s.depth ⊆ pool := by
  have one (s : ReadFloor) : required s ⊆ pool ↔ ∀ r,
      (route s (resolve s.pending r)).take s.depth ⊆ pool :=
    (covers_iff ..).symm.trans (program_cover ..)
  have member (p : Nat) : p ∈ joint held scopes ↔ p ∈ held ∨ ∃ s ∈ scopes, p ∈ required s := by
    simp [joint]
  constructor
  · intro included
    exact ⟨fun p h => included ((member p).mpr (.inl h)),fun s hs =>
      (one s).mp (fun p hp => included ((member p).mpr (.inr ⟨s,hs,hp⟩)))⟩
  · rintro ⟨leases,floors⟩ p hp
    rcases (member p).mp hp with lease | ⟨s,hs,read⟩
    · exact leases lease
    · exact (one s).mpr (floors s hs) read

/-- Requests in a wave share a qualified producer generation through the
    end of that fill. Weights describe alternatives visible at the decision
    cut. They do not give the planner the realized future. -/
structure Wave where
  weight : Nat
  requests : List (List Nat)

def uses (w : Wave) (p : Nat) := w.requests.any (fun r => r.contains p)
theorem coalesced_uses (w : Wave) (p : Nat) :
    uses {w with requests := w.requests.eraseDups} p = uses w p := by
  apply Bool.eq_iff_iff.mpr
  simp [uses, List.any_eq_true]

def score (ws : List Wave) (p : Nat) :=
  (ws.map (fun w => if uses w p then w.weight else 0)).sum
def mass (f : Nat → Nat) (ks : List Nat) := (ks.map f).sum

/-- The physical reference counts one included page per wave, even if many
    actors read it. Rows ks must be distinct for physical accounting. -/
def waveWork (ws : List Wave) (ks : List Nat) :=
  (ws.map (fun w => w.weight * (ks.filter (uses w)).length)).sum

private theorem addMass (f g : Nat → Nat) (ks : List Nat) :
    mass (fun p => f p + g p) ks = mass f ks + mass g ks := by
  induction ks with
  | nil => rfl
  | cons p ps ih =>
    simp only [mass, List.map_cons, List.sum_cons] at ih ⊢
    omega

private theorem inWave (w : Wave) (ks : List Nat) :
    mass (fun p => if uses w p then w.weight else 0) ks = w.weight*(ks.filter (uses w)).length := by
  induction ks with
  | nil => simp [mass]
  | cons p ps ih =>
    cases h : uses w p <;> simp [mass,h,Nat.mul_succ] at ih ⊢ <;> omega

theorem physical_score (ws : List Wave) (ks : List Nat) : mass (score ws) ks = waveWork ws ks := by
  induction ws with
  | nil =>
    induction ks <;> simp_all [mass,score,waveWork]
  | cons w ws ih =>
    change mass (fun p => (if uses w p then w.weight else 0) + score ws p) ks = _
    rw [addMass, inWave, ih]
    rfl

private theorem nextBound (f : Nat → Nat) (xs : List Nat) (cap k : Nat)
    (upper : ∀ p ∈ xs, f p ≤ cap) : mass f (xs.take (k+1)) ≤ cap + mass f (xs.take k) := by
  induction xs generalizing k with
  | nil => simp [mass]
  | cons p ps ih =>
    cases k with
    | zero => simpa [mass] using upper p (by simp)
    | succ n =>
      have tail := ih n (fun t ht => upper t (List.mem_cons_of_mem p ht))
      simp only [List.take_succ_cons, mass, List.map_cons, List.sum_cons] at tail ⊢
      omega

/-- Against *any* alternative subset of the same resident, free, equal-size
    pages. Mandatory covers/leases are fixed and have already been removed. -/
theorem take_best (f : Nat → Nat) (xs : List Nat) (keep : Nat → Bool) (k : Nat)
    (order : xs.Pairwise (fun a b => f b ≤ f a)) (cap : (xs.filter keep).length ≤ k) :
    mass f (xs.filter keep) ≤ mass f (xs.take k) := by
  induction xs generalizing k with
  | nil => simp [mass]
  | cons p ps ih =>
    obtain ⟨upper, tail⟩ := List.pairwise_cons.mp order
    cases h : keep p with
    | false =>
      simp [h] at cap ⊢
      have fit := ih k tail cap
      cases k with
      | zero => simpa using fit
      | succ n =>
        have bound := nextBound f ps (f p) n upper
        exact Nat.le_trans fit bound
    | true =>
      simp [h] at cap ⊢
      cases k with
      | zero => omega
      | succ n =>
        have fit := ih n tail (by omega)
        exact Nat.add_le_add_left fit (f p)

def ranked (ws : List Wave) (eligible : List Nat) :=
  eligible.mergeSort (fun a b => decide (score ws b ≤ score ws a))

theorem optimal_physical (ws : List Wave) (eligible : List Nat) (keep : Nat → Bool) (k : Nat)
    (cap : ((ranked ws eligible).filter keep).length ≤ k) :
    waveWork ws ((ranked ws eligible).filter keep) ≤ waveWork ws ((ranked ws eligible).take k) := by
  have sorted := List.pairwise_mergeSort (le := fun a b => decide (score ws b ≤ score ws a))
    (fun a b c h g => by simp_all; omega) (fun a b => by simp; omega) eligible
  rw [← physical_score, ← physical_score]
  exact take_best _ _ _ _ (by simpa [ranked] using sorted) cap

private theorem partition_mass (f : Nat → Nat) (xs : List Nat) (keep : Nat → Bool) :
    mass f (xs.filter keep) + mass f (xs.filter (fun p => !keep p)) = mass f xs := by
  induction xs with
  | nil => rfl
  | cons p ps ih => cases h : keep p <;> simp [h,mass] at ih ⊢ <;> omega

theorem fewest_refills (ws : List Wave) (eligible : List Nat) (keep : Nat → Bool) (k : Nat)
    (cap : ((ranked ws eligible).filter keep).length ≤ k) :
    waveWork ws ((ranked ws eligible).drop k) ≤
      waveWork ws ((ranked ws eligible).filter (fun p => !keep p)) := by
  let xs := ranked ws eligible
  have best := optimal_physical ws eligible keep k cap
  rw [← physical_score, ← physical_score] at best ⊢
  have part := partition_mass (score ws) xs keep
  have cut : mass (score ws) (xs.take k) + mass (score ws) (xs.drop k) = mass (score ws) xs := by
    simp [mass, ← List.sum_append]
  change mass (score ws) (xs.filter keep) ≤ mass (score ws) (xs.take k) at best
  change mass (score ws) (xs.drop k) ≤ mass (score ws) (xs.filter (fun p => !keep p))
  omega

private def groupA (k : Nat) := decide (k < 220 ∨ (420 ≤ k ∧ k < 500))
private def groupB (k : Nat) := decide (k < 120 ∨ (220 ≤ k ∧ k < 500))
private def exampleCounts (files : Nat) :=
  let a := visible (List.range files) groupA
  let b := visible (List.range files) groupB
  (a.length, b.length, (a.filter groupB).length, (demanded [a,b]).length,
   (demanded [addresses [] a, addresses [] b]).length)

#guard exampleCounts 1000 == (300,400,200,500,580)
#guard exampleCounts 10000 == (300,400,200,500,580)

/-- One mixed wave contains 64 Parser readers and one Runtime reader;
    fifteen equally weighted alternatives contain one Runtime reader.
    A and B have distinct trunks after 16 common pages. In these equations
    the cold leaf work is excluded and the common pages are mandatory. -/
def trunkFills (parser runtime : Nat) := (96-parser) + 16*(96-runtime)
def actorMisses (parser runtime : Nat) := 64*(96-parser) + 16*(96-runtime)
private def issued : List Wave :=
  [⟨1,(List.replicate 64 [0,1]) ++ [[0,2]]⟩, ⟨15,[[0,2]]⟩]
#guard [score issued 0, score issued 1, score issued 2] == [16,1,16]

theorem two_module_cost (f parser runtime : Nat) (affordable : parser+runtime ≤ 96)
    (aFloor : f ≤ parser) (bFloor : f ≤ runtime) :
    trunkFills f (96-f) ≤ trunkFills parser runtime ∧
      actorMisses (96-f) f ≤ actorMisses parser runtime := by
  simp only [trunkFills,actorMisses]; omega

theorem floor_gate (f : Nat) (feasible : f ≤ 48) :
    10*trunkFills f (96-f) ≤ trunkFills (96-f) f ↔ f ≤ 3 := by
  simp only [trunkFills]; omega

example : trunkFills 94 2 = 1506 ∧ trunkFills 2 94 = 126 ∧ trunkFills 48 48 = 816 ∧
    64*300+64*400 = 44800 ∧ 8*(64+16) = 640 := by decide

end Kontinuum.AgentTopologyBatchRetention
