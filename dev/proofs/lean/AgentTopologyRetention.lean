-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import C4ContextPrefix
import Std
namespace Kontinuum.AgentTopologyRetention
open LeanPoo.C4

/-- A logical dense-KV block is addressed by its full causal block history
    (newest first), inside one numerical, position, access and tokenizer binding. -/
def addresses (prior : List B) : List B → List (List B)
  | [] => []
  | x :: xs => (x :: prior) :: addresses (x :: prior) xs

theorem address_append (prior xs ys : List B) :
    addresses prior (xs ++ ys) =
      addresses prior xs ++ addresses (xs.reverse ++ prior) ys := by
  induction xs generalizing prior with
  | nil => simp [addresses]
  | cons x xs ih => simp [addresses, ih, List.append_assoc]

/-- A protected module/overview is a common physical-prefix candidate before
    the leaf is known. The renderer here emits complete sealed token blocks;
    an unfinished block stays outside this certificate. -/
theorem scoped_prefix (leaf : VerifiedOrder g root) (scope : VerifiedOrder g base)
    (path : Ancestor g base root) (found : g.findNode? base = some node)
    (flag : node.suffix = true) (emit : String → List B) :
    (addresses [] (scope.output.reverse.flatMap emit)).IsPrefix
      (addresses [] (leaf.output.reverse.flatMap emit)) := by
  obtain ⟨tail,h⟩ := C4ContextPrefix.wire_prefix emit
    (C4ContextPrefix.ancestor_emission leaf scope path found flag)
  exact ⟨_,by rw [← h, address_append]⟩

private def project : Graph := ⟨[
  ⟨"Project",[],true⟩, ⟨"Overview",[["Project"]],true⟩,
  ⟨"Parser",[["Overview"]],true⟩, ⟨"Legend",[["Project"]],false⟩,
  ⟨"Figure",[["Legend","Parser"]],false⟩, ⟨"File",[["Parser"]],true⟩,
  ⟨"Symbol",[["File"]],false⟩, ⟨"Runtime",[["Overview"]],true⟩]⟩
private def view (n : String) := (linearizeVerified project n).toOption.map (·.output.reverse)
#guard view "Figure" == some ["Project","Overview","Parser","Legend","Figure"]
#guard view "Symbol" == some ["Project","Overview","Parser","File","Symbol"]
#guard view "Runtime" == some ["Project","Overview","Runtime"]

-- Ordinary C3 retains the declared ancestors, but the second module
-- can separate Parser from Project in the emitted order of a detail.
private def ordinary : LeanPoo.Prototype.C3.Graph := [
  ("Project",[]),("Parser",["Project"]),("Other",["Project"]),("View",["Parser","Other"])]
#guard (LeanPoo.Prototype.C3.linearize ordinary "Parser").toOption.map List.reverse ==
  some ["Project","Parser"]
#guard (LeanPoo.Prototype.C3.linearize ordinary "View").toOption.map List.reverse ==
  some ["Project","Other","Parser","View"]

/-- A structural path query can already be bound while a later tool/agent
    reply still chooses its leaf. Each fork here is a fresh Boolean choice. -/
inductive PendingRead (L : Type) where
  | atLeaf (name : L)
  | choose (yes no : PendingRead L)

def alternatives : PendingRead L → List L
  | .atLeaf x => [x]
  | .choose a b => alternatives a ++ alternatives b

def resolve : PendingRead L → List Bool → L
  | .atLeaf x, _ => x
  | .choose a b, r => if r.head? = some true then resolve a r.tail else resolve b r.tail

theorem alternatives_exact (p : PendingRead L) (leaf : L) :
    leaf ∈ alternatives p ↔ ∃ replies, resolve p replies = leaf := by
  induction p with
  | atLeaf x => simp [alternatives, resolve, eq_comm]
  | choose a b ia ib =>
    simp only [alternatives, List.mem_append, ia, ib]
    constructor
    · rintro (⟨r,h⟩ | ⟨r,h⟩)
      · exact ⟨true :: r, by simpa [resolve] using h⟩
      · exact ⟨false :: r, by simpa [resolve] using h⟩
    · rintro ⟨r,h⟩
      by_cases yes : r.head? = some true
      · exact Or.inl ⟨r.tail,by simpa [resolve, yes] using h⟩
      · exact Or.inr ⟨r.tail,by simpa [resolve, yes] using h⟩

/-- Minimum fast-tier pages needed for every authorized continuation to start
    with its first t blocks resident (or the whole path when shorter). Logical
    IDs are canonical bound addresses. Shared storage is charged only once. -/
def cover [DecidableEq P] (paths : List (List P)) (t : Nat) : List P :=
  (paths.flatMap (fun p => p.take t)).eraseDups

def protects (pool : List P) (paths : List (List P)) (t : Nat) : Prop :=
  ∀ p ∈ paths, p.take t ⊆ pool

theorem covers_iff [DecidableEq P] (pool : List P) (paths : List (List P)) (t : Nat) :
    protects pool paths t ↔ cover paths t ⊆ pool := by
  constructor
  · intro h k mem
    obtain ⟨p,hp,hk⟩ := List.mem_flatMap.mp (List.mem_eraseDups.mp mem)
    exact h p hp hk
  · intro h p hp k hk
    exact h (List.mem_eraseDups.mpr (List.mem_flatMap.mpr ⟨p,hp,hk⟩))

theorem program_cover (pool : List P) (p : PendingRead L) (path : L → List P) (t : Nat) :
    protects pool ((alternatives p).map path) t ↔
    ∀ replies, (path (resolve p replies)).take t ⊆ pool := by
  constructor
  · intro safe r
    exact safe _ (List.mem_map.mpr ⟨_,(alternatives_exact ..).mpr ⟨r,rfl⟩,rfl⟩)
  · intro all xs mem
    obtain ⟨leaf,hl,rfl⟩ := List.mem_map.mp mem
    obtain ⟨r,hr⟩ := (alternatives_exact ..).mp hl
    rw [← hr]; exact all r

private theorem distinct [DecidableEq P] (xs : List P) : xs.eraseDups.Nodup := by
  cases xs with
  | nil => simp
  | cons x tail =>
    rw [List.eraseDups_cons, List.nodup_cons]
    exact ⟨by simp, distinct _⟩
termination_by xs.length
decreasing_by exact Nat.lt_succ_of_le (List.length_filter_le ..)

theorem minimum_budget [DecidableEq P] (paths : List (List P)) (t budget : Nat) :
    (∃ pool : List P, pool.length ≤ budget ∧ protects pool paths t) ↔
      (cover paths t).length ≤ budget := by
  constructor
  · rintro ⟨pool,cap,ok⟩
    exact Nat.le_trans ((distinct _).length_le_of_subset ((covers_iff ..).mp ok)) cap
  · intro cap
    exact ⟨cover paths t, cap, (covers_iff ..).mpr (fun _ h => h)⟩

/-- At eviction the candidate may only keep resident generations. Existing
    leases can overlap the new cover and must never be charged twice. -/
theorem live_budget [DecidableEq P] (resident held : List P) (paths : List (List P)) (t cap : Nat) :
    (∃ pool : List P, pool ⊆ resident ∧ held ⊆ pool ∧ protects pool paths t ∧ pool.length ≤ cap) ↔
      let needed := (held ++ cover paths t).eraseDups
      needed ⊆ resident ∧ needed.length ≤ cap := by
  let needed := (held ++ cover paths t).eraseDups
  have members (pool : List P) : needed ⊆ pool ↔ held ⊆ pool ∧ protects pool paths t := by
    rw [covers_iff]
    have mem (x : P) : x ∈ needed ↔ x ∈ held ∨ x ∈ cover paths t := by simp [needed]
    constructor
    · intro h
      exact ⟨fun x hx => h ((mem x).mpr (Or.inl hx)),
             fun x hx => h ((mem x).mpr (Or.inr hx))⟩
    · rintro ⟨h,k⟩ x hx
      exact ((mem x).mp hx).elim (fun hp => h hp) (fun hp => k hp)
  constructor
  · rintro ⟨pool,live,old,ok,limit⟩
    have sub := (members pool).mpr ⟨old,ok⟩
    exact ⟨fun _ h => live (sub h), Nat.le_trans ((distinct _).length_le_of_subset sub) limit⟩
  · rintro ⟨live,limit⟩
    obtain ⟨old,ok⟩ := (members needed).mp (fun _ h => h)
    exact ⟨needed,live,old,ok,limit⟩

/-- Pages 0..15 form the project/overview prefix. Each module owns a
    disjoint interval of 96 contextual pages, followed by 8 cold leaf pages.
    Separate leaves in a module agree on exactly the first 112 pages. -/
private def readPath (m leaf : Nat) :=
  List.range 16 ++ (List.range 96).map (fun j => 16+96*m+j) ++
  (List.range 8).map (fun j => 784+16*m+8*leaf+j)
private def candidates (ms : List Nat) :=
  ms.flatMap (fun m => [readPath m 0, readPath m 1])
private def allModules := candidates (List.range 8)
private def inParser := candidates [3]

#guard (cover allModules 28).length == 112
#guard (cover allModules 29).length == 120
#guard (cover inParser 112).length == 112
#guard (cover inParser 113).length == 114
#guard (readPath 3 1).length == 120

/-- A uniform split is achievable, and no policy can promise all branches
    one more block under the same budget. Numeric premises are supplied by
    the executable union above; the bound applies to arbitrary page sets. -/
theorem tight [DecidableEq P] (paths : List (List P)) (hit cap : Nat)
    (fits : (cover paths hit).length ≤ cap) (short : cap < (cover paths (hit+1)).length) :
    (∃ pool : List P, pool.length ≤ cap ∧ protects pool paths hit) ∧
    ¬ ∃ pool : List P, pool.length ≤ cap ∧ protects pool paths (hit+1) :=
  ⟨(minimum_budget ..).mpr fits, fun h => (Nat.not_le_of_gt short) ((minimum_budget ..).mp h)⟩

/-- Count useful retained pages even when a competing policy can keep and
    later stitch arbitrary noncontiguous pages. The shared pages count on
    every request, the private pages on at most one module. -/
theorem uniform_saved (shared : Nat) (privateCounts : List Nat)
    (modules : privateCounts.length = 8) (rootCap : shared ≤ 16)
    (capacity : shared + privateCounts.sum ≤ 112) :
    ((privateCounts.map (shared + ·)).sum) ≤ 224 := by
  have total (xs : List Nat) : (xs.map (shared + ·)).sum = xs.length*shared + xs.sum := by
    induction xs with
    | nil => simp
    | cons x xs ih => simp [ih, Nat.succ_mul]; omega
  rw [total, modules]; omega

theorem sparse_worst (shared : Nat) (privateCounts : List Nat)
    (modules : privateCounts.length = 8) (rootCap : shared ≤ 16)
    (capacity : shared + privateCounts.sum ≤ 112) :
    ∃ n ∈ privateCounts, shared + n ≤ 28 := by
  have cap := uniform_saved shared privateCounts modules rootCap capacity
  apply Classical.byContradiction
  intro no
  have each : ∀ n ∈ privateCounts, 29 ≤ shared + n := by
    intro n mem
    apply Classical.byContradiction
    intro small
    exact no ⟨n,mem,by omega⟩
  have lower (xs : List Nat) (ok : ∀ n ∈ xs, 29 ≤ shared+n) :
      29*xs.length ≤ (xs.map (shared+·)).sum := by
    induction xs with
    | nil => simp
    | cons x xs ih =>
      have hx := ok x (by simp)
      have tail := ih (fun n h => ok n (List.mem_cons_of_mem x h))
      simp only [List.length_cons, List.map_cons, List.sum_cons, Nat.mul_succ]
      omega
  have impossible := lower privateCounts each
  rw [modules] at impossible; omega

/-- A wrong nonbinding hint retains another module. Against a max-min split
    paying 92 pages on every read, 10x mean work requires 79/80 correct hints. -/
theorem hint_gate (right wrong : Nat) :
    10*(8*right+104*wrong) ≤ 92*(right+wrong) ↔ 79*wrong ≤ right := by omega

example : 10*8 ≤ 92 ∧ 10*(784+8) > 784+92 := by decide

end Kontinuum.AgentTopologyRetention
