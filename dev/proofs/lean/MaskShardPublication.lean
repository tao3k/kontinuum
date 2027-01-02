-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ActorServiceClock.CohortCoverageAndDeadlineSafety
import TokenizerByteView

namespace Kontinuum.MaskShardPublication

/-- One physical word, one live issue. The history is the acquire's
    reads-from prefix in modification order, newest operation first.
    A foreign store cuts the guaranteed RMW-only release sequence. -/
inductive Mod (P : Type) where
  | release (shard : Nat) (payload : P)
  | relaxed (shard : Nat)
  | foreignStore (value : Nat)
  deriving DecidableEq

def word : List (Mod P) → Nat
  | [] => 0
  | .release k _ :: rest | .relaxed k :: rest => word rest ||| 2^k
  | .foreignStore v :: _ => v

/-- A visibility certificate for payload stores sequenced before a release.
    The certificate traverses only RMWs on the same word. -/
def visible (k : Nat) : List (Mod P) → Option P
  | [] | .foreignStore _ :: _ => none
  | .release i p :: rest => if i = k then some p else visible k rest
  | .relaxed _ :: rest => visible k rest

def isRmw : Mod P → Bool | .foreignStore _ => false | _ => true

theorem release_witness (hist : List (Mod P)) (v : visible k hist = some p) :
    ∃ later earlier, hist = later ++ .release k p :: earlier ∧ later.all isRmw = true := by
  induction hist with
  | nil => simp [visible] at v
  | cons m xs ih =>
    have extend (h : visible k xs = some p) (rmw : isRmw m = true) :
        ∃ later earlier, m::xs = later ++ .release k p :: earlier ∧ later.all isRmw = true := by
      obtain ⟨l,r,eq,ok⟩ := ih h
      exact ⟨m::l,r,by simp [eq],by simp [ok,rmw]⟩
    cases m with
    | foreignStore => simp [visible] at v
    | relaxed => exact extend v rfl
    | release i val =>
      by_cases same : i = k
      · subst i
        simp [visible] at v
        subst val
        exact ⟨[],xs,rfl,rfl⟩
      · exact extend (by simpa [visible,same] using v) rfl

def releases (part : Nat → P) (order : List Nat) := order.map fun k => Mod.release k (part k)

theorem published_bit (part : Nat → P) (order : List Nat) (k : Nat) :
    (word (releases part order)).testBit k = decide (k ∈ order) := by
  induction order with
  | nil => simp [releases,word]
  | cons i rest ih =>
    change ((word (releases part rest)) ||| 2^i).testBit k = _
    by_cases eq : i = k
    · subst i; simp
    · simp [ih,eq,Ne.symm eq]

theorem published_payload (part : Nat → P) (order : List Nat) (k : Nat) (seen : k ∈ order) :
    visible k (releases part order) = some (part k) := by
  induction order with
  | nil => contradiction
  | cons i rest ih =>
    change (if i = k then some (part i) else visible k (releases part rest)) = _
    split
    · next eq => simp [eq]
    · next ne => exact ih (by simpa [Ne.symm ne] using seen)

theorem full_iff (part : Nat → P) (order : List Nat) (n : Nat)
    (bounded : ∀ i ∈ order, i < n) :
    word (releases part order) = 2^n-1 ↔ ∀ i, i < n → i ∈ order := by
  constructor
  · intro full i hi
    have eq := congrArg (fun w : Nat => w.testBit i) full
    simpa [published_bit,hi] using eq
  · intro all
    apply Nat.eq_of_testBit_eq
    intro i
    simp only [published_bit,Nat.testBit_two_pow_sub_one]
    by_cases hi : i < n
    · simp [hi,all i hi]
    · have absent : i ∉ order := fun mem => hi (bounded i mem)
      simp [hi,absent]

/-- The RMW returns the old word. Exactly the transition to full elects
    a notifier; a subsequent duplicate OR cannot elect another. -/
def elections (part : Nat → P) (n : Nat) : List Nat → Nat
  | [] => 0
  | i :: rest =>
    let old := word (releases part rest)
    elections part n rest + (if old ≠ 2^n-1 ∧ old ||| 2^i = 2^n-1 then 1 else 0)

theorem one_notifier (part : Nat → P) (n : Nat) (pos : 0 < n) (order : List Nat)
    (bounded : ∀ i ∈ order, i < n) :
    elections part n order = if word (releases part order) = 2^n-1 then 1 else 0 := by
  induction order with
  | nil =>
    have no : word (releases part []) ≠ 2^n-1 := fun full => by
      have := (full_iff part [] n bounded).mp full 0 pos
      contradiction
    simp [elections,no]
  | cons i rest ih =>
    have tailBound : ∀ k ∈ rest, k < n := fun k m => bounded k (List.mem_cons_of_mem _ m)
    rw [elections,ih tailBound]
    by_cases full : word (releases part rest) = 2^n-1
    · have stays := (full_iff part (i::rest) n bounded).mpr (fun k hk =>
        List.mem_cons_of_mem _ ((full_iff part rest n tailBound).mp full k hk))
      simp [full,stays]
    · change _ = if word (releases part rest) ||| 2^i = 2^n-1 then 1 else 0
      simp [full]

/-- The observer never touches the non-atomic shard slices before the
    acquire and exact bit check. The key includes the original cell lease. -/
def readRow [DecidableEq K] (issued current : K) (n flags : Nat) (storage : Nat → P) :
    Option (K × List P) :=
  if issued = current ∧ 0 < n ∧ flags = 2^n-1 then some (issued,(List.range n).map storage)
  else none

theorem read_complete [DecidableEq K] (key : K) (n : Nat) (nonempty : 0 < n)
    (part storage : Nat → P) (order : List Nat) (bounded : ∀ i ∈ order, i < n)
    (full : word (releases part order) = 2^n-1)
    (memory : ∀ i p, visible i (releases part order) = some p → storage i = p) :
    readRow key key n (word (releases part order)) storage = some (key,(List.range n).map part) := by
  have present := (full_iff part order n bounded).mp full
  have eq : (List.range n).map storage = (List.range n).map part :=
    List.map_congr_left fun i hi => memory i _ (published_payload part order i (present i (List.mem_range.mp hi)))
  simp [readRow,nonempty,full,eq]

theorem old_binding [DecidableEq K] {issued current : K} (old : issued ≠ current)
    (n flags : Nat) (storage : Nat → P) : readRow issued current n flags storage = none := by
  simp [readRow,old]

open TokenPieceMask

/-- The actual shard payloads are the byte-trie worker's selected IDs and
    parser successors. Observing an acquired mask now agrees with the
    normalized source spelling, including holes and partial-token cases. -/
theorem acquired_mask_bit [DecidableEq K] (key : K)
    (ok : TokenizerByteView.qualify current source img = true) (grammar : Snapshot P C)
    (width workers t : Nat) (inside : t < source.length) (pos : 0 < width)
    (room : source.length ≤ workers*width*64) (nonempty : 0 < workers) (order : List Nat)
    (bounded : ∀ i ∈ order, i < workers) (storage : Nat → List (Nat × C)) :
    let s := TokenizerByteView.snapshot img grammar
    let part := fun i => (visit s s.start (index s source.length width i)).2
    let flags := word (releases part order)
    let ref := {grammar with bytes := fun id => TokenizerByteView.content (source[id]?.bind TokenizerByteView.expected)}
    flags = 2^workers-1 →
    (∀ i p, visible i (releases part order) = some p → storage i = p) →
    (readRow key key workers flags storage).map (fun row => readBit row.2 (StructuredBatch.ownerOf width t) t)
      = some (successor ref t).isSome := by
  intro s part flags ref complete memory
  rw [read_complete key workers nonempty part storage order bounded complete memory]
  exact congrArg some (TokenizerByteView.published_mask ok grammar width workers t inside pos room)

open ActorServiceClock
open LineageAttention.Admission (finish dispatch)

/-- The source must provide a visibility horizon for the last writer in
    this scope. Acquire reads may see different permitted prefixes; none
    of the snapshot values or output bits are supplied by the clock. -/
theorem acquired_by_scan [DecidableEq K] (c : Clock) (t n : Nat) (key : K) (positive : 0 < n)
    (part : Nat → P) (observed : Nat → List Nat) (storage : Nat → Nat → P)
    (inScope : ∀ u i, i ∈ observed u → i < n)
    (seen : ∀ u, t ≤ u → u ≤ starts c t .scan → ∀ i, i < n → i ∈ observed u)
    (memory : ∀ u i p, visible i (releases part (observed u)) = some p → storage u i = p) :
    let row := fun u => readRow key key n (word (releases part (observed u))) (storage u)
    MaskNotification.collect key (row (starts c t .scan)) = some ((List.range n).map part) ∧
      t < doneBy c t .scan ∧ doneBy c t .scan ≤ t+9*c.gap := by
  intro row
  apply MaskNotification.mask_by_scan c t key _ row
  intro u lo hi
  exact read_complete key n positive part _ _ (inScope u)
    ((full_iff part _ n (inScope u)).mpr (seen u lo hi)) (memory u)

/-- Convert per-worker publication and propagation bounds into the wake
    time used by the coalescer. The backend supplies any propagation bound;
    the release/acquire ordering alone supplies no time bound. -/
theorem releases_to_seal [DecidableEq K] (c : Clock) (q : Occupancy)
    (reserve last propagation n horizon deadline : Nat) (solo group : Costs) (peers : Nat → Bool)
    (key : K) (positive : 0 < n) (atTime : Nat → Nat) (part : Nat → P)
    (observed : Nat → List Nat) (storage : Nat → Nat → P)
    (finished : ∀ i, i < n → atTime i ≤ last)
    (inScope : ∀ u i, i ∈ observed u → i < n)
    (propagates : ∀ i u, i < n → atTime i + propagation ≤ u →
      u ≤ starts c (last+propagation) .scan → i ∈ observed u)
    (memory : ∀ u i p, visible i (releases part (observed u)) = some p → storage u i = p)
    (fits : finish (gates c (upperFrontier c.gap reserve q)) (route c solo)
      (last+propagation+9*c.gap) ≤ deadline) :
    let t := last+propagation
    let f := upperFrontier c.gap reserve q
    let pick := dispatch (gates c f) (route c solo) (route c group) deadline peers horizon (doneBy c t .scan)
    let row := fun u => readRow key key n (word (releases part (observed u))) (storage u)
    MaskNotification.collect key (row (starts c t .scan)) = some ((List.range n).map part) ∧
      ∃ p, (p = solo ∨ p = group) ∧ route c p = pick.2 ∧
        sealedAt c (frontier c reserve q) p pick.1 ≤ deadline := by
  intro t f pick row
  apply MaskNotification.published_mask_to_seal c q reserve t horizon deadline solo group peers key _ row _ fits
  intro u lo hiScan
  apply read_complete key n positive part _ _ (inScope u) _ (memory u)
  apply (full_iff part _ n (inScope u)).mpr
  intro i hi
  exact propagates i u hi (Nat.le_trans (Nat.add_le_add_right (finished i hi) propagation) lo) hiScan

/-- Even eventually fresh, monotone acquire observations have no fixed
    deadline from ordering alone. All three releases may already exist
    while the actor still observes the initialized word. -/
theorem eventual_visibility_without_deadline (limit : Nat) :
    ∃ observed : Nat → List Nat,
      (∀ u v, u ≤ v → (observed u).IsSuffix (observed v)) ∧
      (∀ u, u ≤ limit → readRow () () 3 (word (releases id (observed u))) id = none) ∧
      (∀ u, limit < u → readRow () () 3 (word (releases id (observed u))) id = some ((),[0,1,2])) := by
  refine ⟨fun u => if u ≤ limit then [] else [2,1,0], ?_, ?_, ?_⟩
  · intro u v h
    by_cases hu : u ≤ limit
    · simp [hu]
    · simp [hu,show ¬ v ≤ limit by omega]
  · intro u hu
    simp [hu,readRow,word,releases]
  · intro u hu
    simp only [ite_eq_right (Nat.not_le.mpr hu)]
    decide

example : word [.release 1 22, .relaxed 0] = 3 ∧
    visible 0 [.release 1 22, .relaxed 0] = none := by decide
example : word [.foreignStore 3, .release 0 11] = 3 ∧
    visible 0 [.foreignStore 3, .release 0 11] = none := by decide

#print axioms acquired_mask_bit
#print axioms acquired_by_scan
#print axioms releases_to_seal
end Kontinuum.MaskShardPublication
