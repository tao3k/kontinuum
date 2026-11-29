-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import CausalChunk
import StructuredBatchService

namespace Kontinuum.MixedResult
open CausalChunk
open StructuredBatch.Greedy (FrozenRow)

/-- B has its own candidate cell. This ceiling covers A's result custody;
    shape, KV and latency guards may further restrict the admissible grants. -/
def extentLimit (remaining required reserved : Nat) (receipt : Bool) :=
  if receipt then
    if 0 < required ∧ required ≤ reserved then remaining else remaining - 1
  else 0

theorem fits_extent_iff (k remaining required reserved : Nat) (receipt : Bool) :
    k ≤ extentLimit remaining required reserved receipt ↔
      k ≤ remaining ∧ (0 < k → receipt = true) ∧
      (0 < k → k = remaining → 0 < required ∧ required ≤ reserved) := by
  cases receipt <;> by_cases fits : 0 < required ∧ required ≤ reserved <;>
    simp [extentLimit,fits] <;> omega

inductive Kind | token | hidden deriving DecidableEq
inductive Value (H : Type) | token (id : Option Nat) | hidden (state : H)
def Value.kind : Value H → Kind | .token _ => .token | .hidden _ => .hidden

/-- The original command owns the destination table. A device value carries
    its kind but has no actor identity. A token of none is an empty mask. -/
structure Sink (Owner : Type) where
  owner : Owner
  kind : Kind

def resolve : List (Sink Owner) → List (Value H) → Option (List (Owner × Value H))
  | [], [] => some []
  | s :: ss, v :: vs =>
    if s.kind = v.kind then (resolve ss vs).map ((s.owner,v) :: ·) else none
  | _, _ => none

theorem resolve_arity {ss : List (Sink Owner)} {vs : List (Value H)} {out}
    (ok : resolve ss vs = some out) : ss.length = vs.length := by
  induction ss generalizing vs out with
  | nil => cases vs <;> simp_all [resolve]
  | cons s ss ih =>
    cases vs with
    | nil => simp [resolve] at ok
    | cons v vs =>
      by_cases same : s.kind = v.kind
      · cases h : resolve ss vs with
        | none => simp [resolve,same,h] at ok
        | some rest => exact congrArg Nat.succ (ih h)
      · simp [resolve,same] at ok

def emit (select : FrozenRow Unit → Option Nat) (head : Row H → FrozenRow Unit)
    (kind : Kind) (r : Row H) : Value H :=
  match kind with | .token => .token (select (head r)) | .hidden => .hidden r.2

private theorem token_key (ls : List (Layer H K)) (r : Row H) : (token ls r).2.1 = r.1 := by
  induction ls generalizing r with
  | nil => rfl
  | cons l ls ih => exact ih (serialOne l l.mem r).2

private theorem scan_keys (ls : List (Layer H K)) (rs : List (Row H)) :
    (scan token ls rs).2.map Prod.fst = rs.map Prod.fst := by
  induction rs generalizing ls with
  | nil => rfl
  | cons r rs ih => simp [scan,token_key,ih]

private theorem kept_keys (rs : List (Row H)) (want : Cell → Bool) :
    (rs.filter (fun r => want r.1)).map Prod.fst = (rs.map Prod.fst).filter want := by
  induction rs with
  | nil => rfl
  | cons r rs ih => cases h : want r.1 <;> simp [h,ih]

private theorem routed (rows : List (Row H)) (sink : Cell → Sink Owner) (head : Row H → FrozenRow Unit) :
    resolve (rows.map (fun r => sink r.1))
      (rows.map (fun r => emit FrozenRow.deviceToken head (sink r.1).kind r)) =
    some (rows.map (fun r => ((sink r.1).owner,emit FrozenRow.referenceToken head (sink r.1).kind r))) := by
  induction rows with
  | nil => rfl
  | cons r rs ih =>
    have same : (head r).deviceToken = (head r).referenceToken :=
      StructuredBatch.Greedy.packed_refines _ _ (head r).ids _ _ _ _ _ (head r).cover (head r).correct
    simp only [List.map_cons,resolve,ih]
    cases (sink r.1).kind <;> simp [Value.kind,emit,same]

/-- Freeze sinks from the input table before launch. Retaining all KV writes
    and only the demanded final queries produces the serial state at every
    layer and the correctly owned token/hidden result at every output.
    The head's frozen mask and rank refer to this row at its computed hidden. -/
theorem from_packed_command (ls : List (Layer H K)) (rs : List (Row H))
    (want : Cell → Bool) (sink : Cell → Sink Owner) (head : Row H → FrozenRow Unit)
    (order : Causal (rs.map Prod.fst)) :
    let issued := ((rs.map Prod.fst).filter want).map sink
    let device := packed want ls rs
    let reference := scan token ls rs
    device.1 = reference.1 ∧
      resolve issued (device.2.map (fun r => emit FrozenRow.deviceToken head (sink r.1).kind r)) =
      some ((reference.2.filter (fun r => want r.1)).map
        (fun r => ((sink r.1).owner,emit FrozenRow.referenceToken head (sink r.1).kind r))) := by
  dsimp only
  rw [packed_refines ls rs want order]
  refine ⟨rfl,?_⟩
  rw [← scan_keys ls rs, ← kept_keys, List.map_map]
  exact routed _ _ _

end Kontinuum.MixedResult
