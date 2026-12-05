-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import LeanPoo.Object.C3
import LeanPoo.Object.Class
import LeanPoo.Object.Incremental
import LeanPoo.Prototype.C3CacheCoherence

namespace Kontinuum.InheritedGraphQuery
open LeanPoo LeanPoo.Object
universe u v
variable {Key : Type u} {Value : Key → Type v}

/-- Retain both kinds of direct contribution. A default-only layer can be
observed when a more specific method calls its inherited continuation. -/
def contributes (program : SlotSyntax Key Value) (key : Key) (name : String) : Bool :=
  match program.declaration name with
  | none => false
  | some decl => (decl.slot key).isSome || (decl.default key).isSome

def project (program : SlotSyntax Key Value) (key : Key) : SlotSyntax Key Value :=
  { program with precedence := program.precedence.filter (contributes program key) }

private theorem foldr_skip {α β : Type _} (keep : α → Bool) (f : α → β → β)
    (idle : ∀ x, keep x = false → ∀ acc, f x acc = acc) (xs : List α) (base : β) :
    (xs.filter keep).foldr f base = xs.foldr f base := by
  induction xs with
  | nil => rfl
  | cons x rest ih =>
    cases hx : keep x <;> simp [hx, ih, idle]

private theorem neutral (p : SlotSyntax Key Value) (key : Key) (n : String)
    (skip : contributes p key n = false) :
    p.layer key n = Prototype.Method.identity ∧ ∀ v, p.defaultAt key n v = v := by
  cases hit : p.declaration n with
  | none => simp [SlotSyntax.layer, SlotSyntax.defaultAt, hit]
  | some decl =>
    cases hs : decl.slot key <;> cases hd : decl.default key <;>
      simp_all [contributes, SlotSyntax.layer, SlotSyntax.defaultAt]

/-- Erase non-contributing ancestry for this query, retaining precedence and
delayed inherited calls. Even an opaque method sees the original final self. -/
theorem project_exact (p : SlotSyntax Key Value) (key : Key) (self : Self Key Value) :
    (project p key).resolve key self = p.resolve key self := by
  unfold SlotSyntax.resolve SlotSyntax.methods
  change ((p.precedence.filter (contributes p key)).foldr
      (fun n m => Prototype.Method.compose (p.layer key n) m) Prototype.Method.identity)
      self (fun _ => (p.precedence.filter (contributes p key)).foldr (p.defaultAt key) none) = _
  rw [foldr_skip _ _ (fun n h m => by
        rw [(neutral p key n h).1, Prototype.Method.compose_identity_left])]
  rw [foldr_skip _ _ (fun n h => (neutral p key n h).2)]

theorem c4_query_exact (p : Plan Key Value) (key : Key) (self : Self Key Value) :
    (project p.slotSyntax key).resolve key self = p.resolve key self :=
  (project_exact _ _ _).trans (p.slotSyntax_resolve key self)

theorem c3_query_exact (p : Object.C3.Plan Key Value) (key : Key) (self : Self Key Value) :
    (project p.program key).resolve key self = p.resolve key self := project_exact _ _ _

private theorem foldr_agrees {α β : Type _} (xs : List α) (f g : α → β → β)
    (agree : ∀ n ∈ xs, f n = g n) (seed : β) : xs.foldr f seed = xs.foldr g seed := by
  induction xs with
  | nil => rfl
  | cons n rest ih =>
    simp only [List.foldr_cons]
    rw [agree n List.mem_cons_self, ih (fun x hx => agree x (List.mem_cons_of_mem _ hx))]

/-- Applying the retained open query of A to B's self yields B's own
resolution. Direct methods and defaults only need to agree at the ordered
contributors for this key. No equality of receivers or other slots is assumed. -/
theorem share_open (a b : SlotSyntax Key Value) (key : Key)
    (order : (project a key).precedence = (project b key).precedence)
    (layer : ∀ n ∈ (project a key).precedence, a.layer key n = b.layer key n)
    (initial : ∀ n ∈ (project a key).precedence, a.defaultAt key n = b.defaultAt key n)
    (selfB : Self Key Value) : (project a key).resolve key selfB = b.resolve key selfB := by
  rw [← project_exact b key selfB]
  unfold SlotSyntax.resolve SlotSyntax.methods
  change ((project a key).precedence.foldr (fun n m => Prototype.Method.compose (a.layer key n) m) _)
    selfB (fun _ => (project a key).precedence.foldr (a.defaultAt key) none) =
    ((project b key).precedence.foldr (fun n m => Prototype.Method.compose (b.layer key n) m) _)
    selfB (fun _ => (project b key).precedence.foldr (b.defaultAt key) none)
  rw [← order, foldr_agrees _ _ _ initial]
  rw [foldr_agrees (project a key).precedence
    (fun n m => Prototype.Method.compose (a.layer key n) m)
    (fun n m => Prototype.Method.compose (b.layer key n) m)
    (fun n hn => by rw [layer n hn])]

/-- Transport a complete renderer input assembled from a declared ordered
read set. Slot values include absence. The resolver-agreement premise is
evaluated on the old final self, as required by LeanPoo's revision theorem. -/
theorem stable_render_inputs [BEq Key] [LawfulBEq Key] [Hashable Key] [DecidableEq Key]
    {oldPlan newPlan : Plan Key Value} {spec : Dependencies Key Value newPlan}
    {roots keys : List Key} (revision : Revision spec roots keys)
    (current : Instance Key Value oldPlan)
    (sameResolver : ∀ k, k ∉ roots → oldPlan.resolve k current.state = newPlan.resolve k current.state)
    {Atom : Type} (render : (k : Key) → Option (Value k) → List Atom) (reads : List Key)
    (clean : ∀ k ∈ reads, k ∉ revision.touched) :
    reads.flatMap (fun k => render k (current.state k)) =
      reads.flatMap (fun k => render k (revision.instanceValue.state k)) := by
  induction reads with
  | nil => rfl
  | cons k ks ih =>
    simp only [List.flatMap_cons]
    rw [revision.stableOutside current sameResolver k (clean k List.mem_cons_self)]
    rw [ih (fun j hj => clean j (List.mem_cons_of_mem _ hj))]

namespace Witness
private abbrev Values := fun (_ : String) => Nat

-- The class declares width, a stable header, and one inherited method
-- whose value observes width on the final receiver.
private def baseClass : ClassSpec String Values :=
  { name := "O", sealed := true, rules := [
    { key := "width", default := some 2 },
    { key := "header", default := some 7 },
    { key := "mask", compute := some (.self fun self => (self "width").map (· + 1)) }] }

private def classGraph : C4.Graph := ⟨[
  ⟨"O", [], true⟩, ⟨"P", [["O"]], false⟩, ⟨"S", [["P"]], true⟩,
  ⟨"M", [["O"]], false⟩, ⟨"N", [["O"]], false⟩,
  ⟨"A", [["M","S"]], false⟩, ⟨"B", [["N","S"]], false⟩]⟩

private def declaration : String → Option (Declaration String Values)
  | "O" => some baseClass.toDeclaration
  | "M" => some (Declaration.empty.withValue "width" 4)
  | "N" => some (Declaration.empty.withValue "width" 8)
  | _ => some Declaration.empty

/-- Shared A/B class fixture used by the edit-to-KV refinement. -/
def schema : Schema String Values := { graph := classGraph, declaration }

private def observe (root : String) := do
  let plan ← Object.compile schema root
  let instanceObject := plan.memoize
  return (plan.precedence.reverse, (project plan.slotSyntax "mask").precedence,
    baseClass.acceptsObject instanceObject, instanceObject.read "mask", instanceObject.read "header")

#guard (observe "A").toOption == some (["O","P","S","M","A"], ["O"], true, some 5, some 7)
#guard (observe "B").toOption == some (["O","P","S","N","B"], ["O"], true, some 9, some 7)

private def acceptsWidthFour (root : String) := do
  let p ← Object.compile schema root
  let narrower := baseClass.derive "WidthFour" [SlotRule.constant "width" 4]
  return narrower.acceptsObject p.memoize

#guard (acceptsWidthFour "A").toOption == some true
#guard (acceptsWidthFour "B").toOption == some false

private def c3Read (root : String) := do
  let rows := classGraph.nodes.map (fun (n : C4.Node) => (n.name, n.parentOrders.flatten))
  let p ← Object.C3.compile (⟨rows, declaration⟩ : Object.C3.Schema String Values) root
  let receiver := (← Object.compile schema root).memoize
  return ((project p.program "mask").precedence, p.resolve "mask" receiver.read)

#guard (c3Read "A").toOption == some (["O"], some 5)
#guard (c3Read "B").toOption == some (["O"], some 9)

-- A methods-only filter drops the default that supplies the actual header.
private def loseDefault := do
  let p ← Object.compile schema "A"
  let slot := p.slotSyntax
  let broken := { slot with precedence := slot.precedence.filter fun n =>
    ((slot.declaration n).bind (fun d => d.slot "header")).isSome }
  return ((project slot "header").precedence, p.memoize.read "header",
    broken.resolve "header" p.memoize.read)

#guard loseDefault.toOption == some (["O"], some 7, none)

-- Both wrappers contribute to the same key. Sorting their identities as a set
-- would conflate two distinct effective methods even on the same numeric seed.
private def wrappedWidth (order : List String) := do
  let root : C4.Node := ⟨"R", [order], false⟩
  let g : C4.Graph := ⟨classGraph.nodes ++ [root]⟩
  let wrapper (op : Nat → Nat) : Declaration String Values :=
    Declaration.empty.withSlot "width" (.computed fun _ inherited => (inherited ()).map op)
  let decl := fun n => if n == "M" then some (wrapper (· + 1))
    else if n == "N" then some (wrapper (· * 2)) else declaration n
  let p ← Object.compile ({ graph := g, declaration := decl } : Schema String Values) "R"
  return ((project p.slotSyntax "width").precedence, p.memoize.read "width")

#guard (wrappedWidth ["M","N"]).toOption == some (["M","N","O"], some 5)
#guard (wrappedWidth ["N","M"]).toOption == some (["N","M","O"], some 6)

end Witness
end Kontinuum.InheritedGraphQuery
