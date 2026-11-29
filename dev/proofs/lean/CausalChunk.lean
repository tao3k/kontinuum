-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import PromptAdmission

namespace Kontinuum.CausalChunk

/-- A root identifies a branch's bound logical sequence. A KV value can be
    the entire packed K/V record at one position in one layer. -/
abbrev Cell := Nat × Nat
abbrev Row (H : Type) := Cell × H
abbrev Mem (K : Type) := Cell → K

structure Layer (H K : Type) where
  kv : Row H → K
  -- Includes Q, the row-local causal attention reduction and the remaining
  -- hidden update. Position, math order, weights and residual are available.
  finishRow : Row H → List K → H
  mem : Mem K

def visible (query key : Cell) : Prop := key.1 = query.1 ∧ key.2 ≤ query.2

def Causal (cells : List Cell) : Prop :=
  cells.Pairwise fun q later => ¬visible q later

def advance (cursor : Nat → Nat) (root : Nat) := fun b =>
  if b = root then cursor b + 1 else cursor b

/-- Advancing the cursor independently per root rules out holes and repeat
    writes. The initial cursors name already-qualified resident prefixes. -/
def Contiguous (cursor : Nat → Nat) : List Cell → Prop
  | [] => True
  | q :: rest => q.2 = cursor q.1 ∧ Contiguous (advance cursor q.1) rest

private theorem lower_bound {c : Nat → Nat} {cs : List Cell} (h : Contiguous c cs)
    {q : Cell} (mem : q ∈ cs) : c q.1 ≤ q.2 := by
  induction cs generalizing c with
  | nil => simp at mem
  | cons x xs ih =>
    rcases List.mem_cons.mp mem with rfl | mem
    · exact Nat.le_of_eq h.1.symm
    · have bound := ih h.2 mem
      simp only [advance] at bound
      split at bound <;> omega

theorem ordered_by_actor {c : Nat → Nat} {cs : List Cell} (h : Contiguous c cs) : Causal cs := by
  induction cs generalizing c with
  | nil => exact .nil
  | cons x xs ih =>
    refine .cons (fun y mem overlap => ?_) (ih h.2)
    have bound := lower_bound h.2 mem
    obtain ⟨root,pos⟩ := overlap
    simp [advance,root] at bound
    have eq := h.1
    omega

def putKV (l : Layer H K) (m : Mem K) (r : Row H) : Mem K :=
  fun cell => if cell = r.1 then l.kv r else m cell

def scatter (l : Layer H K) (rs : List (Row H)) (m : Mem K) := rs.foldl (putKV l) m

def readPrefix (m : Mem K) (q : Cell) :=
  (List.range (q.2+1)).map fun i => m (q.1,i)

def finish (l : Layer H K) (m : Mem K) (r : Row H) : Row H :=
  (r.1,l.finishRow r (readPrefix m r.1))

def serialOne (l : Layer H K) (m : Mem K) (r : Row H) :=
  let w := putKV l m r
  (w,finish l w r)

def scan (step : S → I → S × O) (s : S) : List I → S × List O
  | [] => (s,[])
  | x :: xs =>
    let (s',y) := step s x
    let (t,ys) := scan step s' xs
    (t,y :: ys)

theorem scatter_frame (l : Layer H K) (rs : List (Row H)) (m : Mem K) (key : Cell)
    (outside : ∀ r ∈ rs, key ≠ r.1) : scatter l rs m key = m key := by
  induction rs generalizing m with
  | nil => rfl
  | cons r rs ih =>
    change scatter l rs (putKV l m r) key = _
    rw [ih _ (fun x hx => outside x (by simp [hx]))]
    simp [putKV,outside r (by simp)]

theorem prefix_after_scatter (l : Layer H K) (rs : List (Row H)) (m : Mem K) (q : Cell)
    (safe : ∀ r ∈ rs, ¬visible q r.1) :
    readPrefix (scatter l rs m) q = readPrefix m q := by
  apply List.map_congr_left
  intro i hi
  apply scatter_frame
  intro r hr eq
  apply safe r hr
  rw [← eq]
  exact ⟨rfl, Nat.le_of_lt_succ (List.mem_range.mp hi)⟩

/-- Layer-major dispatch: publish every projected K/V before any query.
    In the final layer only selected rows run the remainder of the layer. -/
def batch (l : Layer H K) (want : Cell → Bool) (rs : List (Row H)) :=
  let m := scatter l rs l.mem
  (m,(rs.filter fun r => want r.1).map (finish l m))

private theorem full_layer (l : Layer H K) (rs : List (Row H)) (m : Mem K)
    (order : Causal (rs.map Prod.fst)) :
    scan (serialOne l) m rs =
      (scatter l rs m, rs.map (finish l (scatter l rs m))) := by
  induction rs generalizing m with
  | nil => rfl
  | cons r rs ih =>
    obtain ⟨head,tail⟩ := List.pairwise_cons.mp order
    have keep := prefix_after_scatter l rs (putKV l m r) r.1
      (fun x hx => head x.1 (List.mem_map_of_mem hx))
    simp only [scan,serialOne,scatter,List.foldl_cons,List.map_cons]
    rw [ih _ tail]
    simp [scatter,finish] at keep ⊢
    rw [keep]

private theorem filter_finish (l : Layer H K) (m : Mem K) (rs : List (Row H)) (want : Cell → Bool) :
    (rs.filter fun r => want r.1).map (finish l m) =
      (rs.map (finish l m)).filter fun r => want r.1 := by
  induction rs with
  | nil => rfl
  | cons r rs ih => cases h : want r.1 <;> simp [finish,h] at ih ⊢ <;> exact ih

theorem selected_layer (l : Layer H K) (want : Cell → Bool) (rs : List (Row H))
    (order : Causal (rs.map Prod.fst)) :
    batch l want rs =
      let (m,allRows) := scan (serialOne l) l.mem rs
      (m,allRows.filter fun r => want r.1) := by
  rw [full_layer l rs l.mem order]
  exact congrArg (Prod.mk _) (filter_finish ..)

/-- One token traverses all layers before the next token starts. -/
def token : List (Layer H K) → Row H → List (Layer H K) × Row H
  | [],r => ([],r)
  | l :: ls,r =>
    let (m,y) := serialOne l l.mem r
    let (tail,z) := token ls y
    ({l with mem := m} :: tail,z)

private theorem factor (l : Layer H K) (ls : List (Layer H K)) (rs : List (Row H)) :
    scan token (l :: ls) rs =
      let (m,ys) := scan (serialOne l) l.mem rs
      let (tail,out) := scan token ls ys
      ({l with mem := m} :: tail,out) := by
  induction rs generalizing l ls with
  | nil => rfl
  | cons r rs ih =>
    simp only [scan,token]
    rw [ih]
    rfl

def packed (want : Cell → Bool) : List (Layer H K) → List (Row H) →
    List (Layer H K) × List (Row H)
  | [],rs => ([],rs.filter fun r => want r.1)
  | [l],rs =>
    let (m,ys) := batch l want rs
    ([{l with mem := m}],ys)
  | l :: next :: ls,rs =>
    let (m,ys) := batch l (fun _ => true) rs
    let (tail,out) := packed want (next :: ls) ys
    ({l with mem := m} :: tail,out)

private theorem no_layers (rs : List (Row H)) : scan (@token H K) [] rs = ([],rs) := by
  induction rs with
  | nil => rfl
  | cons r rs ih => simp [scan,token,ih]

/-- Equal K/V at every layer and logical address, and equal demanded hidden
    outputs at the original row keys, for any depth, weights and reference
    primitive arithmetic. The physical lowering owes the exact primitive laws. -/
theorem packed_refines (ls : List (Layer H K)) (rs : List (Row H)) (want : Cell → Bool)
    (order : Causal (rs.map Prod.fst)) :
    packed want ls rs =
      let (done,allRows) := scan token ls rs
      (done,allRows.filter fun r => want r.1) := by
  induction ls generalizing rs with
  | nil => rw [no_layers]; rfl
  | cons l ls ih =>
    rw [factor,full_layer l rs l.mem order]
    cases ls with
    | nil =>
      simp [packed,batch,no_layers,filter_finish]
    | cons next tail =>
      have allRows : rs.filter (fun _ => true) = rs := List.filter_eq_self.mpr (by simp)
      simp [packed,batch,allRows]
      have ord : Causal ((rs.map (finish l (scatter l rs l.mem))).map Prod.fst) := by
        simpa [List.map_map,Function.comp_def,finish] using order
      rw [ih _ ord]
      simp

def pageWrite (address : Cell → Nat) (l : Layer H K) (mem : Nat → K) (r : Row H) :=
  fun i => if i = address r.1 then l.kv r else mem i

/-- Metal lanes can scatter in another order. Independent writes commute.
    The checked allocator supplies distinct destinations for distinct writers. -/
theorem shuffle_scatter (address : Cell → Nat) (l : Layer H K) (mem : Nat → K)
    {rows issued : List (Row H)} (permutation : rows.Perm issued)
    (unique : ∀ x ∈ rows, ∀ y ∈ rows, address x.1 = address y.1 → x = y) :
    rows.foldl (pageWrite address l) mem = issued.foldl (pageWrite address l) mem := by
  apply permutation.foldl_eq'
  intro x hx y hy m
  funext i
  by_cases same : address x.1 = address y.1
  · rw [unique x hx y hy same]
  · by_cases atX : i = address x.1
    · simp [pageWrite,atX,same]
    · simp [pageWrite,atX]

private theorem scatter_agrees_at (l : Layer H K) (xs : List (Row H)) (q : Cell)
    (m n : Mem K) (eq : m q = n q) : scatter l xs m q = scatter l xs n q := by
  induction xs generalizing m n with
  | nil => exact eq
  | cons x xs ih =>
    apply ih
    simp [putKV,eq]

/-- Only live addresses versus writes need separation. Two read-only roots
    can resolve to the very same physical prefix. -/
theorem paged_cell (address : Cell → Nat) (l : Layer H K) (physical : Nat → K)
    (rows : List (Row H)) (q : Cell)
    (isolated : ∀ r ∈ rows, address q = address r.1 → q = r.1) :
    (rows.foldl (pageWrite address l) physical) (address q) =
      scatter l rows (fun c => physical (address c)) q := by
  induction rows generalizing physical with
  | nil => rfl
  | cons x xs ih =>
    simp only [List.foldl_cons,scatter]
    rw [ih _ (fun y hy => isolated y (by simp [hy]))]
    apply scatter_agrees_at
    simp [pageWrite,putKV,show (address q = address x.1) ↔ q = x.1 from
      ⟨isolated x (by simp),fun h => congrArg address h⟩]

theorem paged_query (address : Cell → Nat) (l : Layer H K) (physical : Nat → K)
    {rows issued : List (Row H)} (permutation : rows.Perm issued)
    (unique : ∀ x ∈ rows, ∀ y ∈ rows, address x.1 = address y.1 → x = y) (query : Row H)
    (isolated : ∀ c, visible query.1 c → ∀ r ∈ rows, address c = address r.1 → c = r.1) :
    finish l (fun c => issued.foldl (pageWrite address l) physical (address c)) query =
      finish l (scatter l rows (fun c => physical (address c))) query := by
  rw [← shuffle_scatter address l physical permutation unique]
  suffices same : readPrefix (fun c => rows.foldl (pageWrite address l) physical (address c)) query.1 =
      readPrefix (scatter l rows (fun c => physical (address c))) query.1 by
    simp [finish,same]
  apply List.map_congr_left
  intro i hi
  exact paged_cell _ _ _ _ _ (isolated _ ⟨rfl,Nat.le_of_lt_succ (List.mem_range.mp hi)⟩)

def embedRows (embed : Nat → H) (root : Nat) : Nat → List Nat → List (Row H)
  | _,[] => []
  | pos,id :: tail => ((root,pos),embed id) :: embedRows embed root (pos+1) tail

theorem embed_contiguous (embed : Nat → H) (root : Nat) (ids : List Nat)
    (cursor : Nat → Nat) (pos : Nat) (atPos : pos = cursor root) :
    Contiguous cursor ((embedRows embed root pos ids).map Prod.fst) := by
  induction ids generalizing pos cursor with
  | nil => trivial
  | cons id ids ih =>
    exact ⟨atPos,ih (advance cursor root) (pos+1) (by simp [advance,atPos])⟩

private theorem embed_values (embed : Nat → H) (root : Nat) (ids : List Nat) (pos : Nat) :
    (embedRows embed root pos ids).map Prod.snd = ids.map embed := by
  induction ids generalizing pos with
  | nil => rfl
  | cons id ids ih => simp [embedRows,ih]

/-- Consume a chunk of the canonical vector adopted by the actor. The peer
    supplies a decode operand under the same bound model. A fresh peer root
    and the original per-root cursors imply the order required by the layer
    refinement, including a partial chunk with only the peer's hidden output. -/
theorem from_adopted_prompt (provider : PromptAdmission.Provider) (job : PromptAdmission.Job)
    (head : PromptAdmission.Head) (ok : (PromptAdmission.adopt provider job head).accepted = true)
    (layers : EngineRefinement.Binding → List (Layer H K)) (embedding : EngineRefinement.Binding → Nat → H)
    (peer : Row H) (aRoot : Nat) (distinct : aRoot ≠ peer.1.1) :
    ∃ p, (PromptAdmission.adopt provider job head).head = .ready job p ∧
      provider.reference job.model job.policy job.input = some p.ids ∧
      ∀ (cached inputs remaining : List Nat) (cursor : Nat → Nat), p.ids = cached ++ inputs ++ remaining →
        inputs ≠ [] → cursor aRoot = cached.length → cursor peer.1.1 = peer.1.2 →
        let rs := peer :: embedRows (embedding job.model) aRoot cached.length inputs
        let want := fun q => decide (q = peer.1 ∨
          (remaining = [] ∧ q = (aRoot,p.ids.length-1)))
        rs.tail.map Prod.snd = ((p.ids.drop cached.length).take inputs.length).map (embedding job.model) ∧
        (want (aRoot,cached.length+inputs.length-1) = true ↔ remaining = []) ∧
        packed want (layers job.model) rs =
          let (done,allRows) := scan token (layers job.model) rs
          (done,allRows.filter fun r => want r.1) := by
  obtain ⟨p,_,ready,canonical⟩ := PromptAdmission.accepted_prompt provider job head ok
  refine ⟨p,ready,canonical,?_⟩
  intro cached inputs remaining cursor splitInputs _nonempty atA atB rs want
  refine ⟨?_,?_,?_⟩
  · simp [rs,splitInputs,List.append_assoc,embed_values]
  · have other : (aRoot,cached.length+inputs.length-1) ≠ peer.1 :=
      fun h => distinct (congrArg Prod.fst h)
    by_cases done : remaining = [] <;> simp [want,other,done,splitInputs]
  · apply packed_refines
    apply ordered_by_actor (c := cursor)
    exact ⟨atB.symm,embed_contiguous _ _ inputs _ _ (by simp [advance,distinct,atA])⟩

/-- Logical per-query-head visits for inclusive dense causal attention. -/
def keyVisits (cells : List Cell) := (cells.map fun c => c.2 + 1).sum

theorem three_plus_one_work :
    let rows : List Cell := [(52,21),(41,12),(41,13),(41,14)]
    let selected := rows.filter (fun c => c == (52,21) || c == (41,14))
    rows.length = 4 ∧ selected.length = 2 ∧ keyVisits rows = 64 ∧ keyVisits selected = 37 := by decide

#print axioms ordered_by_actor
#print axioms paged_query
#print axioms packed_refines
#print axioms from_adopted_prompt
end Kontinuum.CausalChunk
