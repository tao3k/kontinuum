-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import GreedyScoreReturn
import StructuredStreamRenewal

namespace Kontinuum.RankedHeadReceipt
open GreedyScoreReturn StructuredBatch.Greedy

/-- Ordered subset of non-NaN IDs. The dictionary, including its order,
    belongs to the original ticket. A missing dictionary ID denotes a NaN. -/
def count : Nat → Nat
  | 0 => 1
  | n+1 => 1+(n+1)*count n

def pack (dict : List Nat) : List Nat → Nat
  | [] => 0
  | t :: ts => 1 + dict.length * pack (dict.erase t) ts + dict.idxOf t

def read : Nat → List Nat → Nat → Option (List Nat)
  | _,_,0 => some []
  | 0,_,_+1 => none
  | fuel+1,dict,n+1 => do
    let t ← dict[n % dict.length]?
    return t :: (← read fuel (dict.erase t) (n / dict.length))

theorem codec (xs dict : List Nat) (unique : xs.Nodup) (cover : xs ⊆ dict) :
    pack dict xs < count dict.length ∧ read dict.length dict (pack dict xs) = some xs := by
  induction xs generalizing dict with
  | nil =>
    cases h : dict.length <;> simp [pack,read,count] <;> omega
  | cons t ts ih =>
    obtain ⟨absent,distinct⟩ := List.nodup_cons.mp unique
    have mem := cover List.mem_cons_self
    have sub : ts ⊆ dict.erase t := by
      intro v hv
      have ne : v ≠ t := fun e => absent (e ▸ hv)
      exact (List.mem_erase_of_ne ne).2 (cover (List.mem_cons_of_mem t hv))
    obtain ⟨small,back⟩ := ih (dict.erase t) distinct sub
    have idx := List.idxOf_lt_length_of_mem mem
    have len := List.length_erase_of_mem mem
    cases h : dict.length with
    | zero => omega
    | succ k =>
      have shrunk : (dict.erase t).length = k := by omega
      rw [shrunk] at small back
      let v := pack (dict.erase t) ts
      have pos : 0 < dict.length := by omega
      have bound := Nat.mul_le_mul_left dict.length (Nat.succ_le_of_lt small)
      have digit : (dict.length*v+dict.idxOf t)%dict.length = dict.idxOf t := by
        simp [Nat.add_mod,Nat.mod_eq_of_lt idx]
      have quotient : (dict.length*v+dict.idxOf t)/dict.length = v := by
        simp [Nat.mul_add_div pos,Nat.div_eq_of_lt idx]
      constructor
      · simp only [pack,count]
        rw [Nat.mul_succ, h] at bound
        rw [h] at idx ⊢
        omega
      · rw [show pack dict (t::ts) = (dict.length*v+dict.idxOf t)+1 by simp [pack,v]; omega]
        simp [read,digit,quotient,List.getElem?_eq_getElem idx,List.getElem_idxOf idx,back,v]

def sane (w : Nat → Word) (t : Nat) := decide (magnitude (w t) ≤ 2139095040)
def keys (v : Nat) (w : Nat → Word) := key v (fun _ => true) w
def ranked (v : Nat) (w : Nat → Word) (dict : List Nat) :=
  (dict.filter (sane w)).mergeSort (fun a b => decide (keys v w b ≤ keys v w a))

def answer (order fresh : List Nat) : Result :=
  if fresh.all (order.contains ·) then
    ((order.filter (fresh.contains ·)).head?.map Result.token).getD .empty
  else .invalidScore

private theorem max_cap (k : Nat → Nat) (xs : List Nat) (cap : Nat)
    (h : ∀ t ∈ xs, k t ≤ cap) : maximum (xs.map k) ≤ cap := by
  induction xs with
  | nil => simp [maximum]
  | cons t ts ih =>
    exact Nat.max_le.mpr ⟨h t List.mem_cons_self,ih (fun x hx => h x (by simp [hx]))⟩

private theorem covers (xs m : List Nat) : m.all (xs.contains ·) = true ↔ m ⊆ xs := by
  rw [List.all_eq_true]
  constructor
  · intro h t ht; simpa using h t ht
  · intro h t ht; simpa using h ht

private theorem no_fault (xs m : List Nat) : answer xs m ≠ .invalidScore ↔ m ⊆ xs := by
  by_cases h : m ⊆ xs
  · unfold answer
    rw [ite_eq_left ((covers xs m).mpr h)]
    cases (xs.filter (m.contains ·)).head? <;> simp [h]
  · unfold answer
    rw [ite_eq_right (fun ok => h ((covers xs m).mp ok))]
    simp [h]

private theorem drop_unseen (t : Nat) (xs m : List Nat) (out : t ∉ m) :
    answer (t::xs) m = answer xs m := by
  have cover : m ⊆ t::xs ↔ m ⊆ xs := by
    constructor
    · intro sub x hx; rcases List.mem_cons.mp (sub hx) with rfl | rest
      · exact False.elim (out hx)
      · exact rest
    · exact fun sub x hx => List.mem_cons_of_mem t (sub hx)
  unfold answer
  simp only [covers,cover]
  simp [out]

private theorem head_takes (x : Nat) (xs m : List Nat) (sub : m ⊆ x::xs) (wanted : x ∈ m) :
    answer (x::xs) m = .token x := by
  unfold answer
  rw [ite_eq_left ((covers _ _).mpr sub)]
  simp [wanted]

/-- Singletons reveal every poison bit. A pair whose members are clean
    reveals their relative order. Only queries inside the frozen dictionary
    are needed to distinguish two legal ordered subsets. -/
theorem identifiable (dict xs ys : List Nat) (dx : xs.Nodup) (dy : ys.Nodup)
    (cx : xs ⊆ dict) (cy : ys ⊆ dict)
    (observed : ∀ m : List Nat, m ⊆ dict → m.Nodup → m.length ≤ 2 → answer xs m = answer ys m) : xs = ys := by
  induction xs generalizing ys with
  | nil =>
    cases ys with
    | nil => rfl
    | cons y tail =>
      have eq := observed [y] (by simpa using cy List.mem_cons_self) (by simp) (by simp)
      simp [answer] at eq
  | cons x tail ih =>
    have members (t : Nat) (inside : t ∈ dict) : t ∈ x::tail ↔ t ∈ ys := by
      have eq := observed [t] (by simpa using inside) (by simp) (by simp)
      have lhs := no_fault (x::tail) [t]
      rw [eq] at lhs
      simpa using lhs.symm.trans (no_fault ys [t])
    cases ys with
    | nil => exact False.elim (List.not_mem_nil ((members x (cx List.mem_cons_self)).mp List.mem_cons_self))
    | cons y rest =>
      have hx := (members x (cx List.mem_cons_self)).mp List.mem_cons_self
      have hy := (members y (cy List.mem_cons_self)).mpr List.mem_cons_self
      have same : x = y := by
        by_cases e : x = y
        · exact e
        have pair := observed [x,y] (by simp [cx List.mem_cons_self,cy List.mem_cons_self])
          (by simp [e]) (by simp)
        have leftSub : [x,y] ⊆ x::tail := by
          exact List.cons_subset.mpr ⟨List.mem_cons_self,List.cons_subset.mpr ⟨hy,by simp⟩⟩
        have rightSub : [x,y] ⊆ y::rest := by
          exact List.cons_subset.mpr ⟨hx,List.cons_subset.mpr ⟨List.mem_cons_self,by simp⟩⟩
        rw [head_takes _ _ _ leftSub (by simp), head_takes _ _ _ rightSub (by simp)] at pair
        exact Result.token.inj pair
      subst y
      obtain ⟨ax,nx⟩ := List.nodup_cons.mp dx
      obtain ⟨ay,ny⟩ := List.nodup_cons.mp dy
      apply congrArg (x :: ·)
      apply ih rest nx ny (fun _ ht => cx (List.mem_cons_of_mem x ht))
        (fun _ ht => cy (List.mem_cons_of_mem x ht))
      intro m allowed distinct size
      by_cases present : x ∈ m
      · have lose (l : List Nat) (absent : x ∉ l) : answer l m = .invalidScore := by
          apply Classical.byContradiction
          exact fun unequal => absent ((no_fault l m).mp unequal present)
        rw [lose tail ax,lose rest ay]
      · simpa only [drop_unseen _ _ _ present] using observed m allowed distinct size

theorem exact_result (v : Nat) (w : Nat → Word) (dict fresh : List Nat)
    (fits : v ≤ 2147483648) (du : dict.Nodup) (fu : fresh.Nodup)
    (subset : fresh ⊆ dict) (bound : ∀ t ∈ dict, t < v) :
    answer (ranked v w dict) fresh = serial v (fun _ => true) w fresh := by
  let r := ranked v w dict
  let k := keys v w
  have perm : r.Perm (dict.filter (sane w)) := List.mergeSort_perm ..
  have spec (t : Nat) : t ∈ r ↔ t ∈ dict ∧ magnitude (w t) ≤ 2139095040 := by
    simpa [sane] using perm.mem_iff (a := t)
  by_cases clean : ∀ t ∈ fresh, t ∈ r
  · have ok : fresh.all (r.contains ·) = true := by simpa using clean
    let kept := r.filter (fresh.contains ·)
    have order : r.Pairwise (fun a b => k b ≤ k a) := by
      have sorted := List.pairwise_mergeSort (le := fun a b => decide (k b ≤ k a))
        (by simp; intro _ _ _ hab hbc; omega) (by simp; intro a b; omega) (dict.filter (sane w))
      simpa [r,k,ranked] using sorted
    have cover : kept.Perm fresh := by
      apply (List.perm_ext_iff_of_nodup ((perm.nodup_iff.mpr (du.filter _)).filter _) fu).mpr
      intro t
      simp; exact fun h => clean t h
    have sorted := order.filter (fresh.contains ·)
    change kept.Pairwise _ at sorted
    have observed := packed fits (fun _ => true) w fresh [kept] (by simpa using cover)
    change answer r fresh = _
    unfold answer
    rw [ite_eq_left ok,← observed]
    change (kept.head?.map Result.token).getD .empty = unpack (maximum [maximum (kept.map k)])
    cases h : kept with
    | nil => rfl
    | cons t ts =>
      rw [h] at sorted cover
      have top := max_cap k ts (k t) (List.pairwise_cons.mp sorted).1
      have member := cover.mem_iff.mp List.mem_cons_self
      have inside := bound t (subset member)
      have good := ((spec t).mp (clean t member)).2
      have single := packed fits (fun _ => true) w [t] [[t]] (by simp)
      change Result.token t = unpack (max (max (k t) (maximum (ts.map k))) 0)
      rw [Nat.max_eq_left top,Nat.max_zero]
      simpa [lanes,maximum,k,keys,serial,leaf,inside,good,choose] using single.symm
  · have bad : fresh.all (r.contains ·) ≠ true := by simpa using clean
    obtain ⟨t,mem,out⟩ : ∃ t ∈ fresh, t ∉ r := by simpa using clean
    have poison : 2139095040 < magnitude (w t) := by
      exact Nat.lt_of_not_ge (fun h => out ((spec t).2 ⟨subset mem,h⟩))
    change answer r fresh = _
    exact (ite_eq_right bad).trans ((invalid_iff v _ w fresh).2 ⟨t,mem,bound t (subset mem),rfl,poison⟩).symm

theorem copied_word (v : Nat) (w : Nat → Word) (dict fresh : List Nat)
    (fits : v ≤ 2147483648) (du : dict.Nodup) (fu : fresh.Nodup)
    (sub : fresh ⊆ dict) (bound : ∀ t ∈ dict, t < v) :
    (read dict.length dict (pack dict (ranked v w dict))).map (answer · fresh) =
      some (serial v (fun _ => true) w fresh) := by
  have perm : (ranked v w dict).Perm (dict.filter (sane w)) := List.mergeSort_perm ..
  have c := codec _ dict (perm.nodup_iff.mpr (du.filter _))
    (fun _ h => (List.mem_filter.mp (perm.mem_iff.mp h)).1)
  rw [c.2]; simp [exact_result v w dict fresh fits du fu sub bound]

example : count 3 = 16 ∧ count 12 = 1302061345 ∧ 2147483648 < count 13 := by decide

private theorem count_mono {a b : Nat} (h : a ≤ b) : count a ≤ count b := by
  induction h with
  | refl => exact Nat.le_refl _
  | step _ ih =>
    apply Nat.le_trans ih
    simp only [count,Nat.succ_mul]
    omega

theorem one_signed_slot (n : Nat) : count n ≤ 2147483648 ↔ n ≤ 12 := by
  constructor
  · intro fit
    apply Nat.le_of_not_gt
    intro wide
    have h := count_mono (show 13 ≤ n by omega)
    have tooLarge : 2147483648 < count 13 := by decide
    omega
  · intro narrow
    exact Nat.le_trans (count_mono narrow) (by decide)

theorem loaded_return {h} (p : MaskedHead.Profile h) (b a : MaskedHead.Row h)
    (legal : MaskedHead.legal p = true) (fits : p.rows ≤ 2147483648)
    (bl : MaskedHead.Loaded p b) (al : MaskedHead.Loaded p a)
    (same : SharedProjection.SameOperands p b a) (sub : a.candidates ⊆ b.candidates) :
    (read b.candidates.length b.candidates
      (pack b.candidates (ranked p.rows (MaskedHead.physicalWord p b) b.candidates))).map
      (answer · a.candidates) = some (serial p.rows (MaskedHead.eligible p a)
        (MaskedHead.logicalWord p a) (List.range p.rows)) := by
  have bound (t : Nat) (ht : t ∈ b.candidates) :=
    List.mem_range.mp (List.mem_filter.mp (bl.exactIds.mem_iff.mp ht)).1
  rw [copied_word _ _ _ _ fits (bl.exactIds.nodup_iff.mpr ((List.nodup_range).filter _))
    (al.exactIds.nodup_iff.mpr ((List.nodup_range).filter _)) sub bound]
  have groups : [a.candidates].flatten.Perm a.candidates := by simp
  apply congrArg some
  rw [← packed fits _ _ _ _ groups, ← from_projection p a legal al fits _ groups]
  apply congrArg unpack
  unfold lanes
  simp only [List.map_cons,List.map_nil,maximum,Nat.max_zero]
  apply congrArg maximum
  apply List.map_congr_left
  intro t ht
  have eq := SharedProjection.original_score p b a same t (bound t (sub ht))
  by_cases good : magnitude (MaskedHead.physicalWord p a t) ≤ 2139095040 <;>
    simp [key,leaf,encode,bound t (sub ht),eq,good]

open StructuredStreamRenewal StructuredStreamRenewal.ReservedExample ActorServiceClock

/-- Physical high water in a fixed fungible pool. Conversion finishes and
    the original fence retires before B starts. Source and destination
    both exist during conversion. Other commitments include A's child. -/
def highWater (base source scratch saved peer : Nat) :=
  max (base+source+scratch+saved) (base+saved+peer)

def gated (frames : Nat → List UInt8) (base source scratch saved cap : Nat)
    (peer : Nat → Nat) : Service :=
  ⟨fun i t => if highWater base source scratch saved (peer i) ≤ cap
    then some (endOfRow t).receipt else none, fun k _ => writer (frames k)⟩

/-- Each reachable B row actually spends capacity on its decode. The
    reserved host, GPU, join and B writer service come from the imported
    eight-permit fixture. A's writer can remain parked throughout. -/
theorem protected_cuts (frames : Nat → List UInt8) (initial n base source scratch saved cap : Nat)
    (peer : Nat → Nat) (size : ∀ k < n, (frames k).length ≤ 12)
    (room : ∀ i < 2*n, highWater base source scratch saved (peer i) ≤ cap) :
    let s := gated frames base source scratch saved cap peer
    ∀ k < n, ∃ t e, s.grantAt profile unit initial k = some t ∧
      s.frame profile unit k t = some e ∧ e.flushed ≤ initial+k*245+236 := by
  dsimp only
  let s := gated frames base source scratch saved cap peer
  have allCuts := (horizon s profile unit initial n (by
    intro k hk t _
    let a := endOfRow t
    let mid := regrant unit a.adopted a.joined
    exact ⟨a,endOfRow mid,by simp [s,gated,room (2*k) (by omega),a],
      within t,by simp [s,gated,room (2*k+1) (by omega),mid,a],within mid,writer_fits _ (size k hk)⟩)).2
  intro k hk
  obtain ⟨t,e,grant,flush,bound⟩ := allCuts k hk
  exact ⟨t,e,grant,flush,by change e.flushed ≤ initial+k*245+98+89+49 at bound; omega⟩

#print axioms identifiable
#print axioms copied_word

/-- An append-only cursor whose existing blocks are already in base.
    Pages remain resident during the protected horizon. -/
def pageWork (cursor width price work i : Nat) :=
  work + (blocks (cursor+i+1) width - blocks cursor width)*price

def rowLimit (cursor width price available : Nat) :=
  (blocks cursor width + available/price)*width - cursor

private theorem blocks_le {tokens width limit : Nat} (positive : 0 < width) :
    blocks tokens width ≤ limit ↔ tokens ≤ limit*width := by
  cases tokens with
  | zero => simp [blocks]
  | succ n =>
    have div : n/width < limit ↔ n < limit*width := Nat.div_lt_iff_lt_mul positive
    simp only [blocks]
    omega

theorem paged_fit (base source scratch saved cap cursor width price work i : Nat)
    (w : 0 < width) (p : 0 < price)
    (convert : base+source+scratch+saved ≤ cap) (fixed : base+saved+work ≤ cap) :
    highWater base source scratch saved (pageWork cursor width price work i) ≤ cap ↔
      i+1 ≤ rowLimit cursor width price (cap-(base+saved+work)) := by
  let avail := cap-(base+saved+work)
  let existing := blocks cursor width
  let bound := existing+avail/price
  have cursorFits : cursor ≤ bound*width := by
    apply (blocks_le w).1
    exact Nat.le_add_right ..
  have byBlocks := blocks_le (tokens := cursor+i+1) (limit := bound) w
  have byPrice := Nat.le_div_iff_mul_le p
    (x := blocks (cursor+i+1) width-existing) (y := avail)
  unfold highWater pageWork
  rw [Nat.max_le, and_iff_right convert]
  change base+saved+(work+(_-existing)*price) ≤ cap ↔ i+1 ≤ bound*width-cursor
  calc
    _ ↔ (blocks (cursor+i+1) width-existing)*price ≤ avail := by dsimp [avail]; omega
    _ ↔ blocks (cursor+i+1) width-existing ≤ avail/price := by exact byPrice.symm
    _ ↔ blocks (cursor+i+1) width ≤ bound := Nat.sub_le_iff_le_add'
    _ ↔ cursor+i+1 ≤ bound*width := byBlocks
    _ ↔ i+1 ≤ bound*width-cursor := by omega

theorem cursor23_four_frames (frames : Nat → List UInt8) (initial : Nat)
    (size : ∀ k < 4, (frames k).length ≤ 12) :
    let s := gated frames 12 4 2 1 23 (pageWork 23 8 1 9)
    (∀ k < 4, ∃ t e, s.grantAt profile unit initial k = some t ∧
      s.frame profile unit k t = some e ∧ e.flushed ≤ initial+k*245+236) ∧
    (s.rowAt 8 initial).isSome ∧ s.rowAt 9 initial = none := by
  dsimp only
  refine ⟨protected_cuts frames initial 4 12 4 2 1 23 _ size ?_, ⟨rfl,rfl⟩⟩
  intro i hi
  apply (paged_fit 12 4 2 1 23 23 8 1 9 i (by decide) (by decide) (by decide) (by decide)).2
  change i+1 ≤ 9
  omega

#print axioms loaded_return
#print axioms one_signed_slot
#print axioms protected_cuts
#print axioms cursor23_four_frames
end Kontinuum.RankedHeadReceipt
