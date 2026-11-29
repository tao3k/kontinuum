-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ProducerSlice

namespace Kontinuum.HiddenScratch

/-- Canonical backing and physical cells, after resolving suballocation aliases.
    All writers in the qualification domain use the same address units. -/
structure Span where
  backing : Nat
  base : Nat
  count : Nat

def address (s : Span) (i : Nat) := (s.backing, s.base + i)
def disjoint (a b : Span) := a.backing ≠ b.backing ∨
  a.base + a.count ≤ b.base ∨ b.base + b.count ≤ a.base

private theorem overlaps {a b : Span} {i j : Nat} (ai : i < a.count) (bj : j < b.count)
    (same : address a i = address b j) : ¬ disjoint a b := by
  obtain ⟨backing, cell⟩ := Prod.mk.inj same
  rintro (apart | left | right)
  · exact apart backing
  · omega
  · omega

/-- Bounds in a linear extension of qualified device order. Store and load
    occurrences need not be adjacent or cover the tensor in lane order. -/
structure Window where
  firstStore : Nat
  storesDone : Nat
  firstLoad : Nat
  loadsDone : Nat

def compatible (s t : Span) (a b : Window) :=
  disjoint s t ∨ a.loadsDone ≤ b.firstStore ∨ b.loadsDone ≤ a.firstStore

inductive Phase | firstStore | storesDone | firstLoad | loadsDone

def atPhase (w : Window) : Phase → Nat
  | .firstStore => w.firstStore
  | .storesDone => w.storesDone
  | .firstLoad => w.firstLoad
  | .loadsDone => w.loadsDone

/-- Strict paths of resource-qualified dependencies for this physical recipe.
    Equal positions in a host FIFO do not supply an edge. -/
inductive Path {α : Type} (edge : α → α → Prop) : α → α → Prop
  | direct {x y} : edge x y → Path edge x y
  | extend {x y z} : Path edge x y → edge y z → Path edge x z

private theorem path_time (clock : α → Nat) (honors : ∀ a b, edge a b → clock a ≤ clock b)
    (p : Path edge x y) : clock x ≤ clock y := by
  induction p with
  | direct h => exact honors _ _ h
  | extend _ h ih => exact Nat.le_trans ih (honors _ _ h)

/-- Admission inspects the recipe once, independently of a particular
    execution. Ordering may span multiple dispatches or entry boundaries. -/
structure Recipe (T : Type) where
  span : T → Span
  edge : (T × Phase) → (T × Phase) → Prop
  produces : ∀ t, Path edge (t,.storesDone) (t,.firstLoad)
  placements : ∀ t u, t ≠ u → disjoint (span t) (span u) ∨
    Path edge (t,.loadsDone) (u,.firstStore) ∨ Path edge (u,.loadsDone) (t,.firstStore)

abbrev Stores (T : Type) := Nat → Option (T × Nat)

def memoryAt (span : T → Span) (data : Nat → T → Nat → V) (events : Stores T)
    (initial : Nat × Nat → V) : Nat → Nat × Nat → V
  | 0 => initial
  | n+1 => fun cell => match events n with
    | none => memoryAt span data events initial n cell
    | some (t,i) => if address (span t) i = cell then data n t i
        else memoryAt span data events initial n cell

def memory (span : T → Span) (data : T → Nat → V) := memoryAt span (fun _ => data)

/-- Every visible write to these backings is enumerated. Each lane's final
    store is its promised occurrence. Earlier writes may hold arbitrary data.
    T identifies a producer region
    of the original submission; it can distinguish several versions per ticket. -/
structure Schedule (T : Type) extends Recipe T where
  window : T → Window
  events : Stores T
  stored : T → Nat → Nat
  emit : ∀ t i, i < (span t).count → events (stored t i) = some (t,i)
  scope : ∀ n t i, events n = some (t,i) → i < (span t).count ∧
    n ≤ stored t i ∧ (window t).firstStore ≤ n ∧ n < (window t).storesDone
  honors : ∀ a b, edge a b → atPhase (window a.1) a.2 ≤ atPhase (window b.1) b.2
  readExtent : ∀ t, (window t).firstLoad < (window t).loadsDone

private theorem Schedule.visible (s : Schedule T) (t : T) :
    (s.window t).storesDone ≤ (s.window t).firstLoad :=
  path_time (fun x : T × Phase => atPhase (s.window x.1) x.2) s.honors (s.produces t)

private theorem Schedule.safe (s : Schedule T) (t u : T) (different : t ≠ u) :
    compatible (s.span t) (s.span u) (s.window t) (s.window u) := by
  rcases s.placements t u different with d | before | after
  · exact Or.inl d
  · exact Or.inr (Or.inl (path_time _ s.honors before))
  · exact Or.inr (Or.inr (path_time _ s.honors after))

theorem reads_latest (s : Schedule T) (data : Nat → T → Nat → V) (initial : Nat × Nat → V)
    (t : T) (i r : Nat) (inside : i < (s.span t).count)
    (reading : (s.window t).firstLoad ≤ r ∧ r < (s.window t).loadsDone) :
    memoryAt s.span data s.events initial r (address (s.span t) i) = data (s.stored t i) t i := by
  let w := s.stored t i
  have write : s.events w = some (t,i) := s.emit t i inside
  obtain ⟨_, _, lo, hi⟩ := s.scope _ _ _ write
  have own := s.visible t
  have stable : ∀ n, w < n → n ≤ r →
      memoryAt s.span data s.events initial n (address (s.span t) i) = data w t i := by
    intro n
    induction n with
    | zero => omega
    | succ n ih =>
      intro after before
      by_cases first : n = w
      · subst n
        simp [memoryAt,write]
      · have prev := ih (by omega) (by omega)
        cases h : s.events n with
        | none => simpa [memoryAt,h] using prev
        | some slot =>
          rcases slot with ⟨u,j⟩
          obtain ⟨uj, time, startU, endU⟩ := s.scope _ _ _ h
          have untouched : address (s.span u) j ≠ address (s.span t) i := by
            intro same
            by_cases ut : u = t
            · subst u
              have ji := (Prod.mk.inj same).2
              have : j = i := by omega
              subst j
              change n ≤ w at time
              omega
            · rcases s.safe u t ut with apart | earlier | later
              · exact overlaps uj inside same apart
              · have := s.visible u
                have := s.readExtent u
                omega
              · omega
          simpa [memoryAt,h,untouched] using prev
  exact stable r (by omega) (Nat.le_refl r)

theorem reads_produced (s : Schedule T) (data : T → Nat → V) (initial : Nat × Nat → V)
    (t : T) (i r : Nat) (inside : i < (s.span t).count)
    (reading : (s.window t).firstLoad ≤ r ∧ r < (s.window t).loadsDone) :
    memory s.span data s.events initial r (address (s.span t) i) = data t i :=
  reads_latest s (fun _ => data) initial t i r inside reading

open MaskedHead ProducerSlice GreedyScoreReturn GreedyScoreReturn.SharedProjection

/-- The physical projection reads the device memory independently for each lane
    and candidate. A banked, tiled or reordered read has the same result if
    every such load falls within this version's qualified lifetime. -/
theorem projection_return [DecidableEq K] (s : Schedule T) (t : T)
    (p : Profile h) (rules : Rules V) (a b : Branch V rules)
    (left right : Env (Option K)) (resolve : Nat → K → Option V)
    (la : Bound a.input left resolve) (lb : Bound b.input right resolve)
    (ok : check p.graph rules (matched left right) (operand p) = true)
    (tensor : V → Fin h → MaskedHead.Word) (producer client : Row h)
    (data : T → Nat → MaskedHead.Word) (initial : Nat × Nat → MaskedHead.Word)
    (size : h ≤ (s.span t).count) (loadAt : Nat → Fin h → Nat)
    (loads : ∀ tok i, (s.window t).firstLoad ≤ loadAt tok i ∧ loadAt tok i < (s.window t).loadsDone)
    (write : ∀ i : Fin h, data t i.val = producer.input (operand p) i)
    (pa : producer.input (operand p) = tensor (runNodes a.compute a.input p.graph.before (operand p)))
    (pb : client.input (operand p) = tensor (runNodes b.compute b.input p.graph.before (operand p)))
    (binding : producer.binding = client.binding) (math : producer.math = client.math)
    (weights : ∀ x, x < p.rows*h → producer.physical x = client.physical x)
    (legal : MaskedHead.legal p = true) (loaded : Loaded p client) (fits : p.rows ≤ 2^31)
    (ids : List Nat) (demand : ∀ tok ∈ client.candidates, tok ∈ ids)
    (groups : List (List Nat)) (partition : groups.flatten.Perm client.candidates) :
    readRow (materialize ids (fun tok => eval producer.math
        (fun i => memory s.span data s.events initial (loadAt tok i) (address (s.span t) i.val))
        (fun i => producer.physical (tok*h+i.val)) p.sparse)) p.rows groups =
      some (wire (serial p.rows (eligible p client) (logicalWord p client) (List.range p.rows))) := by
  have each (tok : Nat) : (fun i : Fin h =>
      memory s.span data s.events initial (loadAt tok i) (address (s.span t) i.val)) = producer.input (operand p) := by
    funext i
    exact (reads_produced s data initial t i.val _ (Nat.lt_of_lt_of_le i.isLt size) (loads tok i)).trans (write i)
  simp only [each]
  exact shared_row p rules a b left right resolve la lb ok tensor producer client pa pb binding math weights
    legal loaded fits ids demand groups partition

#print axioms projection_return
end Kontinuum.HiddenScratch
