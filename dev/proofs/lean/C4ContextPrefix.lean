-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import LeanPoo.C4.VerifiedOrder
import LeanPoo.Prototype.C3

namespace Kontinuum.C4ContextPrefix
open LeanPoo.C4

/-- A checked marked ancestor protects its whole emitted order, including
ordinary nodes inherited by that ancestor. Both orders use one graph snapshot. -/
theorem ancestor_emission (rootOrder : VerifiedOrder g root) (baseOrder : VerifiedOrder g base)
    (path : Ancestor g base root) (found : g.findNode? base = some node) (flag : node.suffix = true) :
    baseOrder.output.reverse.IsPrefix rootOrder.output.reverse := by
  obtain ⟨output, _, trace, front, suffix⟩ := rootOrder.ancestor_suffix path found flag
  obtain ⟨_, checked⟩ := baseOrder.derivation
  obtain ⟨same, _⟩ := trace.unique checked
  exact ⟨front.reverse, by rw [← suffix, List.reverse_append, same]⟩

/-- Per-node stable rendering extends the order guarantee to wire elements.
Whole-prompt tokenization is a subsequent consumer with its own contract. -/
theorem wire_prefix {α} (render : String → List α) {a b : List String}
    (before : a.IsPrefix b) : (a.flatMap render).IsPrefix (b.flatMap render) := by
  obtain ⟨tail,rfl⟩ := before
  exact ⟨tail.flatMap render, by simp⟩

private def graph : Graph := ⟨[
  ⟨"O", [], true⟩, ⟨"P", [["O"]], false⟩, ⟨"S", [["P"]], true⟩,
  ⟨"M", [["O"]], false⟩, ⟨"N", [["O"]], false⟩,
  ⟨"A", [["M","S"]], false⟩, ⟨"B", [["N","S"]], false⟩]⟩

private def emit (g : Graph) (root : String) :=
  (linearizeVerified g root).toOption.map (fun order => order.output.reverse)

#guard emit graph "A" == some ["O","P","S","M","A"]
#guard emit graph "B" == some ["O","P","S","N","B"]
#guard emit graph "S" == some ["O","P","S"]
#guard ((emit graph "A").getD []).takeWhile
  (fun name => ((graph.findNode? name).map Node.suffix).getD false) == ["O"]

-- A cold session can look up a key only if that boundary is also offered by
-- its own request. One stable token per rendered node, no hash collisions.
private def globalKeys (ids : List String) (stratum : String → Nat) := Id.run do
  let mut keys := [ids.takeWhile (fun n => ((graph.findNode? n).map Node.suffix).getD false)]
  for i in [:ids.length] do
    let s := stratum ids[i]!
    if (s == 1 || s == 2) && (ids[i+1]?.map stratum != some s) then
      keys := ids.take (i+1) :: keys
  return keys

private def crossHit (left right : List (List String)) :=
  ((left.filter right.contains).map List.length).foldl max 0

private def hitAt (mixinStratum : Nat) (addCertified : Bool) := Id.run do
  let level := fun n => if n == "O" then 0 else if n == "P" then 1 else
    if n == "S" then 2 else if n == "M" || n == "N" then mixinStratum else 4
  let keys := fun root =>
    let normal := globalKeys ((emit graph root).getD []) level
    if addCertified then ((emit graph "S").getD []) :: normal else normal
  return crossHit (keys "A") (keys "B")

#guard hitAt 2 false == 2 && hitAt 2 true == 3
#guard hitAt 3 false == 3 && hitAt 3 true == 3

-- C3 accepts this diamond. Requiring two incomparable parent orders as
-- exact suffixes is inconsistent, even though both descend from O.
private def diamond : Graph := ⟨[
  ⟨"O",[],true⟩, ⟨"X",[["O"]],true⟩, ⟨"Y",[["O"]],true⟩,
  ⟨"D",[["X","Y"]],false⟩]⟩
#guard (LeanPoo.Prototype.C3.linearize
    [("O",[]),("X",["O"]),("Y",["O"]),("D",["X","Y"])] "D").toOption ==
  some ["D","X","Y","O"]
#guard linearizeVerified diamond "D" matches .error .incompatibleSuffixes

/-- The precedence list is the dependency footprint. Every parent row's
entire order is embedded in the child's order by the node certificate. -/
theorem transport_trace (trace : GraphTrace old root output tail)
    (agree : ∀ name ∈ output, old.findNode? name = fresh.findNode? name) :
    GraphTrace fresh root output tail := by
  induction trace with
  | node found rows names parents certificate ih =>
    apply GraphTrace.node ((agree _ (by simp [NodeCertified.output])).symm.trans found)
      rows names _ certificate
    intro row present
    apply ih row present
    have kept := certificate.preserves
      (List.mem_append_left _ (List.mem_map.mpr ⟨row, present, rfl⟩))
    exact fun name member => agree name (kept.subset member)

/-- A new snapshot may change unrelated roots. Its reachable name uniqueness
is required even if every first lookup still agrees. The proof is erased. -/
def reuseOrder (cached : VerifiedOrder old root)
    (agree : ∀ name ∈ cached.output, old.findNode? name = fresh.findNode? name)
    (uniqueNames : LinearizeState.ReachableUnique fresh root) : VerifiedOrder fresh root :=
  { output := cached.output
    derivation := cached.derivation.elim fun tail trace => ⟨tail, transport_trace trace agree⟩
    accepted := cached.derivation.elim fun _ trace =>
      linearizeChecked_unique_complete (transport_trace trace agree) uniqueNames }

structure OrderReuseEvidence (cached : VerifiedOrder old root) (fresh : Graph) : Prop where
  agree : ∀ name ∈ cached.output, old.findNode? name = fresh.findNode? name
  uniqueNames : LinearizeState.ReachableUnique fresh root

/-- Evidence providers may decline any hit. Both exits preserve the reference
solver's exact result, including its error in the fallback case. -/
def reuseOrResolve (cached : VerifiedOrder old root) (fresh : Graph)
    (hit : Option (PLift (OrderReuseEvidence cached fresh))) : Except Error (List String) :=
  match hit with
  | some _ => .ok cached.output
  | none => linearizeChecked fresh root

theorem reuseOrResolve_exact (cached : VerifiedOrder old root) (fresh : Graph)
    (hit : Option (PLift (OrderReuseEvidence cached fresh))) :
    reuseOrResolve cached fresh hit = linearizeChecked fresh root := by
  cases hit with
  | none => rfl
  | some e => exact (reuseOrder cached e.down.agree e.down.uniqueNames).accepted.symm

private def unrelated : Graph := ⟨graph.nodes ++ [⟨"U", [["B"]], false⟩]⟩
#guard (graph.findNode? "U").isNone && (unrelated.findNode? "U").isSome
#guard emit unrelated "A" == some ["O","P","S","M","A"]

-- A second declaration can preserve every first lookup and still invalidate the root.
private def duplicateP : Graph := ⟨graph.nodes ++ [⟨"P", [["O"]], false⟩]⟩
#guard ((emit graph "A").getD []).all (fun n => graph.findNode? n == duplicateP.findNode? n)
#guard linearizeVerified duplicateP "A" matches .error (.duplicateNode "P")

/-- With a common deterministic transition and initial binding, matching
tokens allow the old prefix state to stand in for cold prefill at that cut. -/
theorem resume_at_match {σ τ : Type} (step : σ → τ → σ) (initial : σ)
    (stored wanted : List τ) (cut : Nat) (h : stored.take cut = wanted.take cut) :
    (wanted.drop cut).foldl step ((stored.take cut).foldl step initial) =
      wanted.foldl step initial := by
  rw [h, ← List.foldl_append, List.take_append_drop]

private theorem record_tokens {τ : Type} (tokens acc : List τ) :
    tokens.foldl (fun s t => s ++ [t]) acc = acc ++ tokens := by
  induction tokens generalizing acc with
  | nil => simp
  | cons x xs ih => simp [List.foldl_cons, ih, List.append_assoc]

/-- An engine seeking equality for every deterministic causal state cannot
universally exchange two distinct input streams. A recording state separates them. -/
theorem universal_state_eq_iff {τ : Type} (a b : List τ) :
    (∀ (σ : Type) (step : σ → τ → σ) (initial : σ),
      a.foldl step initial = b.foldl step initial) ↔ a = b := by
  constructor
  · intro allSteps
    simpa only [record_tokens, List.nil_append] using
      allSteps (List τ) (fun s t => s ++ [t]) []
  · rintro rfl
    exact fun _ _ _ => rfl

namespace Layout

-- Four roots request all three-of-four subsets. One token per node, including
-- the protected common base and each private root. Orders below are in wire order.
private def names := ["R0", "R1", "R2", "R3"]
private def chunks := ["a", "b", "c", "d"]
private def fixed := [["a","b","c"], ["a","b","d"], ["a","c","d"], ["b","c","d"]]
private def adaptive := [["a","b","c"], ["a","b","d"], ["c","d","a"], ["c","d","b"]]

private def requests (layout : List (List String)) :=
  names.zipWith (fun root xs => ["O"] ++ xs ++ [root]) layout

private def requestGraph (layout : List (List String)) : Graph := ⟨
  [⟨"O", [], true⟩] ++ chunks.map (fun c => ⟨c, [["O"]], false⟩) ++
    names.zipWith (fun root xs => ⟨root, [xs.reverse ++ ["O"]], false⟩) layout⟩

-- The cost oracle is independent of the C4 solver. Check its two witnessed
-- input layouts against the real solver, including all emitted framing nodes.
#guard names.map (emit (requestGraph fixed)) == (requests fixed).map some
#guard names.map (emit (requestGraph adaptive)) == (requests adaptive).map some

private def lcp : List String → List String → Nat
  | x :: xs, y :: ys => if x == y then 1 + lcp xs ys else 0
  | _, _ => 0

private def trieWork (rows : List (List String)) : Nat :=
  (rows.flatMap (fun xs => (List.range xs.length).map (fun k => xs.take (k+1)))).eraseDups.length

private def oneResidentWork (previous : List String) : List (List String) → Nat
  | [] => 0
  | xs :: rest =>
    xs.length - min (lcp previous xs) (xs.length - 1) + oneResidentWork xs rest

-- Enumerate positions for the new head, recursively permuting the tail.
private def permutations {α : Type} : List α → List (List α)
  | [] => [[]]
  | x :: xs => (permutations xs).flatMap fun ys =>
      (List.range (ys.length+1)).map fun i => ys.take i ++ [x] ++ ys.drop i

private theorem permutations_spec {α : Type} (source candidate : List α) :
    candidate ∈ permutations source ↔ source.Perm candidate := by
  induction source generalizing candidate with
  | nil => simp [permutations]
  | cons x xs ih =>
    constructor
    · intro present
      obtain ⟨ys, generated, middle⟩ := List.mem_flatMap.mp present
      obtain ⟨i, _, rfl⟩ := List.mem_map.mp middle
      rw [List.append_assoc]
      apply List.perm_cons_append_cons
      change xs.Perm (ys.take i ++ ys.drop i)
      rw [List.take_append_drop]
      exact (ih ys).mp generated
    · intro perm
      obtain ⟨left, right, rfl⟩ := List.append_of_mem (perm.mem_iff.mp List.mem_cons_self)
      have rest := (perm.trans List.perm_middle).cons_inv
      apply List.mem_flatMap.mpr
      refine ⟨left ++ right, (ih _).mpr rest, List.mem_map.mpr ⟨left.length, ?_, ?_⟩⟩
      · simp only [List.mem_range, List.length_append]
        omega
      · simp

private def layouts : List (List String) → List (List (List String))
  | [] => [[]]
  | row :: rest => (permutations row).flatMap fun p => (layouts rest).map (p :: ·)

-- Fixing any one global chunk order costs 14 trie edges. Independent layouts
-- can reach 13, the minimum among all 6^4 possibilities for these four roots.
private def globalCosts := (permutations chunks).map fun order =>
  trieWork (requests (fixed.map (fun row => order.filter row.contains)))
private def layoutCosts := (layouts fixed).map (fun rows => trieWork (requests rows))
#guard globalCosts.length == 24 && globalCosts.all (· == 14)
#guard layoutCosts.length == 1296 && layoutCosts.min? == some 13
#guard trieWork (requests adaptive) == 13

-- Preserve the fixed inputs and vary only service order, cold start, one live path.
private def serviceCosts := (permutations (requests fixed)).map (oneResidentWork [])
#guard serviceCosts.length == 24 && serviceCosts.min? == some 14
#guard oneResidentWork [] (requests fixed) == 14
private def interleaved := (([0, 2, 1, 3] : List Nat).map (fun i => (requests fixed)[i]!))
#guard oneResidentWork [] interleaved == 15 && trieWork interleaved == 14

-- R2 in the adaptive plan gets a longer hit on a warm copy of its proposed
-- prompt, while changing exactly the request that the causal engine executes.
private def original := (requests fixed)[2]!
private def proposed := (requests adaptive)[2]!
#guard lcp proposed original == 1 && min (lcp proposed proposed) (proposed.length-1) == 4
-- An order-sensitive deterministic state: folding tokens records the causal history.
#guard original.foldl (fun (s : List String) t => t :: s) [] !=
  proposed.foldl (fun (s : List String) t => t :: s) []

end Layout

end Kontinuum.C4ContextPrefix
