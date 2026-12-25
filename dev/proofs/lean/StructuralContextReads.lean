-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ClauseSuffixRejoin
import Std.Data.HashMap.Lemmas

namespace Kontinuum.StructuralContextReads
open ClauseSuffixRejoin

/-- Query IDs identify a bound provider, projection, ordering and authority.
    Source keys include membership buckets, ranked frontiers and absence. -/
abbrev Index := Std.HashMap Nat (List Nat)
def bucket (idx : Index) (k : Nat) := idx[k]?.getD []
def add (idx : Index) (q k : Nat) : Index := idx.insert k (q :: bucket idx k)
def register (idx : Index) (q : Nat) (keys : List Nat) : Index :=
  keys.foldl (fun acc k => add acc q k) idx

theorem bucket_add (idx : Index) (q k j x : Nat) :
    x ∈ bucket (add idx q k) j ↔ (j = k ∧ x = q) ∨ x ∈ bucket idx j := by
  by_cases h : j = k
  · subst j; simp [bucket, add]
  · have rev : k ≠ j := Ne.symm h
    simp [bucket, add, Std.HashMap.getElem?_insert, h, rev]

theorem bucket_register (idx : Index) (q : Nat) (keys : List Nat) (j x : Nat) :
    x ∈ bucket (register idx q keys) j ↔ (x = q ∧ j ∈ keys) ∨ x ∈ bucket idx j := by
  induction keys generalizing idx with
  | nil => simp [register]
  | cons k ks ih =>
    change x ∈ bucket (register (add idx q k) q ks) j ↔ _
    rw [ih, bucket_add]
    simp only [List.mem_cons]
    grind

def indexRows (rows : List (Nat × List Nat)) : Index :=
  rows.foldl (fun acc row => register acc row.1 row.2) {}

private theorem indexed (rows : List (Nat × List Nat)) (idx : Index) (k q : Nat) :
    q ∈ bucket (rows.foldl (fun acc row => register acc row.1 row.2) idx) k ↔
    (∃ row ∈ rows, q = row.1 ∧ k ∈ row.2) ∨ q ∈ bucket idx k := by
  induction rows generalizing idx with
  | nil => simp
  | cons row rest ih =>
    simp only [List.foldl_cons, ih, bucket_register, List.mem_cons]
    grind

/-- Warm work looks up only changed source keys, deduplicating candidate IDs. -/
def affected (idx : Index) (writes : List Nat) : List Nat :=
  (writes.flatMap (bucket idx)).eraseDups

theorem affected_iff (rows : List (Nat × List Nat)) (writes : List Nat) (q : Nat) :
    q ∈ affected (indexRows rows) writes ↔
      ∃ k ∈ writes, ∃ row ∈ rows, q = row.1 ∧ k ∈ row.2 := by
  simp only [affected, List.mem_eraseDups, List.mem_flatMap, indexRows, indexed]
  have empty (k : Nat) : bucket ({} : Index) k = [] := by simp [bucket]
  simp [empty]

theorem independent_owners (owners writes : List Nat) (q : Nat) :
    q ∈ affected (indexRows (owners.map fun k => (k,[k]))) writes ↔
    q ∈ writes ∧ q ∈ owners := by
  rw [affected_iff]
  simp only [List.mem_map]
  constructor
  · rintro ⟨k, hk, _, ⟨j, hj, rfl⟩, rfl, he⟩
    have same : k = q := by simpa using he
    exact ⟨same ▸ hk,hj⟩
  · rintro ⟨hw, ho⟩
    exact ⟨q, hw, (q,[q]), ⟨q,ho,rfl⟩, rfl, by simp⟩


def dependencies (world : Nat → V) (program : Suffix Nat V D) :=
  (record world program).1.map Prod.fst

/-- An unaffected query has the same complete trace and ordered answer.
    D may include exact rendered bytes, ordered owners or a token fragment.
    On a hit neither record call is needed at runtime. -/
theorem indexed_answer (world live : Nat → V) (writes : List Nat)
    (complete : ∀ k, k ∉ writes → live k = world k)
    (program : Suffix Nat V D) (q : Nat) (rows : List (Nat × List Nat))
    (installed : (q,dependencies world program) ∈ rows)
    (hit : q ∉ affected (indexRows rows) writes) :
    record live program = record world program := by
  apply replay
  intro pair observed
  have absent : pair.1 ∉ writes := by
    intro hw
    exact hit ((affected_iff ..).2 ⟨pair.1,hw,_,installed,rfl,List.mem_map.mpr ⟨pair,observed,rfl⟩⟩)
  have fromTrace : ∀ p : Suffix Nat V D, ∀ kv ∈ (record world p).1, world kv.1 = kv.2 := by
    intro p
    induction p with
    | done => simp [record]
    | read k next ih =>
      intro kv mem
      rcases List.mem_cons.mp mem with rfl | tail
      · rfl
      · exact ih _ _ tail
  exact congrArg some ((complete _ absent).trans (fromTrace _ pair observed))

/-- Compose the provider's ordered answer with the real tokenizer seam and
    numerical entry state. S contains all contextual reads for a dense
    segment, or its own independently certified entry for an isolated lane. -/
theorem indexed_segment (old live : Nat → V) (writes : List Nat)
    (complete : ∀ k, k ∉ writes → live k = old k)
    (p : Suffix Nat V D) (q : Nat) (rows : List (Nat × List Nat))
    (installed : (q,dependencies old p) ∈ rows)
    (hit : q ∉ affected (indexRows rows) writes)
    (encode : Seam → D → List Token) (oldSeam newSeam : Seam) (seam : oldSeam = newSeam)
    (produce : S → List Token → K) (oldEntry newEntry : S) (entry : oldEntry = newEntry) :
    produce newEntry (encode newSeam (record live p).2) =
    produce oldEntry (encode oldSeam (record old p).2) := by
  rw [indexed_answer old live writes complete p q rows installed hit, seam, entry]

/-- A static read summary is sufficient for one numerical producer only if
    its locality is proved at fixed positions and numerical bindings. -/
theorem reuse_producer (reads : List Nat) (f : (Nat → V) → K)
    (law : ∀ a b, (∀ k ∈ reads, a k = b k) → f a = f b)
    (old live : Nat → V) (covered : ∀ k ∈ reads, old k = live k) : f old = f live :=
  law old live covered

/-- The same second fragment can have different dense causal state. -/
example : ([1,7] : List Nat).getLast? = [2,7].getLast? ∧ [1,7].sum ≠ [2,7].sum := by decide

/-- Fixed-order token blocks with bound tokenizer seams. The journal
    supplies the earliest possibly changed block of each dirty span.
    A deletion/insertion nominates the first shifted block. -/
def firstTouched (limit : Nat) (starts : List Nat) := starts.foldr min limit

theorem first_le_start (limit j : Nat) (starts : List Nat) (h : j ∈ starts) :
    firstTouched limit starts ≤ j := by
  induction starts with
  | nil => cases h
  | cons x xs ih =>
    rcases List.mem_cons.mp h with rfl | mem
    · exact Nat.min_le_left ..
    · exact Nat.le_trans (Nat.min_le_right ..) (ih mem)

def prefixTokens (atBlock : Nat → List Token) : Nat → List Token
  | 0 => []
  | n+1 => prefixTokens atBlock n ++ atBlock n

/-- Every changed block is covered by some span beginning at or before it.
    Its upper bound is unnecessary for certifying the prefix. Equality of
    token blocks is a semantic result; prefixTokens is the reference. -/
theorem prefix_from_spans (old live : Nat → List Token) (limit : Nat) (starts : List Nat)
    (cover : ∀ i, i < limit → old i ≠ live i → ∃ s ∈ starts, s ≤ i) :
    prefixTokens old (firstTouched limit starts) = prefixTokens live (firstTouched limit starts) := by
  have bounded : firstTouched limit starts ≤ limit := by
    clear cover
    induction starts with
    | nil => exact Nat.le_refl _
    | cons x xs ih => exact Nat.le_trans (Nat.min_le_right ..) ih
  have row (j : Nat) (hj : j < firstTouched limit starts) : old j = live j := by
    apply Classical.byContradiction
    intro differs
    obtain ⟨s,mem,le⟩ := cover j (Nat.lt_of_lt_of_le hj bounded) differs
    have first := first_le_start limit s starts mem
    omega
  have equal (k : Nat) (hk : k ≤ firstTouched limit starts) :
      prefixTokens old k = prefixTokens live k := by
    induction k with
    | zero => rfl
    | succ n ih => simp only [prefixTokens, ih (by omega), row n (by omega)]
  exact equal _ (Nat.le_refl _)

/-- Fixed canonical layout: a block query observes its order, tokenizer seam
    and contents. Its ID is its stable ordinal. Compute the dirty block starts
    from source writes via the materialized postings; no warm prefix scan. -/
theorem prefix_from_query_index (old live : Nat → V) (writes : List Nat)
    (complete : ∀ k, k ∉ writes → live k = old k)
    (blocks : Nat → Suffix Nat V (List Token)) (limit : Nat) (rows : List (Nat × List Nat))
    (installed : ∀ i, i < limit → (i,dependencies old (blocks i)) ∈ rows) :
    let cut := firstTouched limit (affected (indexRows rows) writes)
    prefixTokens (fun i => (record old (blocks i)).2) cut =
      prefixTokens (fun i => (record live (blocks i)).2) cut := by
  apply prefix_from_spans
  intro i bound differs
  by_cases dirty : i ∈ affected (indexRows rows) writes
  · exact ⟨i,dirty,Nat.le_refl _⟩
  · have kept := indexed_answer old live writes complete (blocks i) i rows (installed i bound) dirty
    exact False.elim (differs (congrArg Prod.snd kept.symm))

/-- Equal unit host probes on one cold and 63 warm queries. Charge the
    candidate two extra probes per input block at construction. -/
def probeTotals (blocks oldWarm spanCount height : Nat) : Nat × Nat :=
  (blocks + 63*oldWarm, 3*blocks + 63*(spanCount+1+height))

example : firstTouched 1000 [999,997,998] = 997 ∧
    probeTotals 1000 997 3 10 = (63811,3882) ∧
    probeTotals 10000 9997 3 14 = (639811,31134) := by decide
example (b : Nat) :
    (10*(probeTotals 1000 b 3 10).2 ≤ (probeTotals 1000 b 3 10).1 ↔ 601 ≤ b) ∧
    (10*(probeTotals 10000 b 3 14).2 ≤ (probeTotals 10000 b 3 14).1 ↔ 4784 ≤ b) := by
  simp only [probeTotals]; constructor <;> omega

/-- Unit work is per materialized owner/region of equal cost. Both policies
    pay the initial cold pass. b is actual credit per warm turn at the
    strongest comparator, d the warm recomputations at the candidate. -/
def total (n warm charged : Nat) := n + warm * charged
def ten (n warm b d : Nat) : Prop := 10 * total n warm d ≤ total n warm (n-b)
instance (n w b d : Nat) : Decidable (ten n w b d) := inferInstanceAs (Decidable (_ ≤ _))

theorem gate (n warm b d : Nat) (credit : b ≤ n) :
    ten n warm b d ↔ 9*n + 10*(warm*d) + warm*b ≤ warm*n := by
  unfold ten total
  have eq : warm*(n-b) + warm*b = warm*n := by
    rw [← Nat.mul_add, Nat.sub_add_cancel credit]
  omega

example (b : Nat) (bound : b ≤ 1000) : ten 1000 19 b 50 ↔ b ≤ 26 := by
  rw [gate _ _ _ _ bound]; omega
example (b : Nat) (bound : b ≤ 10000) : ten 10000 19 b 500 ↔ b ≤ 263 := by
  rw [gate _ _ _ _ bound]; omega
example : ¬ ten 1000 19 950 50 ∧ ¬ ten 10000 19 9500 500 := by decide

end Kontinuum.StructuralContextReads
