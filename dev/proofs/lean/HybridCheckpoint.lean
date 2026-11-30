-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import EngineRefinement

namespace Kontinuum.HybridCheckpoint

/-- A logical append-only component and an overwriting component. Each may
    represent several layers. The driver can be an intermediate activation. -/
structure Image (K H : Type) where
  kv : List K
  cell : H
  deriving DecidableEq, Repr

structure Law (I K H D : Type) where
  project : Image K H → I → K × D
  update : H → D → H

variable {I K H D : Type}
variable (law : Law I K H D)

def advance (s : Image K H) (i : I) : Image K H :=
  let (k,d) := law.project s i
  ⟨s.kv ++ [k], law.update s.cell d⟩

def run (s : Image K H) (xs : List I) := xs.foldl (advance law) s

/-- Logical values that a qualified provider can retain or reproduce.
    Computing the next pair can depend on both components of current state. -/
def records (s : Image K H) : List I → List (K × D)
  | [] => []
  | i :: rest => law.project s i :: records (advance law s i) rest

private theorem records_length (s : Image K H) (xs : List I) :
    (records law s xs).length = xs.length := by
  induction xs generalizing s with
  | nil => rfl
  | cons i rest ih => simp [records,ih]

theorem joined_records (s : Image K H) (xs ys : List I) :
    records law s (xs ++ ys) = records law s xs ++ records law (run law s xs) ys := by
  induction xs generalizing s with
  | nil => rfl
  | cons i rest ih => simp [records,ih,run]

theorem fields (s : Image K H) (xs : List I) :
    (run law s xs).kv = s.kv ++ (records law s xs).map Prod.fst ∧
    (run law s xs).cell = ((records law s xs).map Prod.snd).foldl law.update s.cell := by
  induction xs generalizing s with
  | nil => simp [run,records]
  | cons i rest ih =>
    have next := ih (advance law s i)
    simpa [run,records,advance,List.append_assoc] using next

/-- Reuse a prefix of the completed physical KV and replay only the
    overwritten component starting at a retained anchor. Missing positions
    cannot silently shorten a requested prefix. The caller authenticates
    the source and restore attempt of both operands before installation. -/
def recover (base : Nat) (saved : H) (kv : List K) (drivers : List D) (count : Nat) :
    Option (Image K H) :=
  if base + count ≤ kv.length ∧ count ≤ drivers.length then
    some ⟨kv.take (base + count), (drivers.take count).foldl law.update saved⟩
  else none

/-- The provider need establish only the two visible prefixes of its actual
    buffers. Unused physical tails may differ, have different lengths, or
    already have been discarded. Leases protect reads during recovery. -/
theorem recover_prefix (s : Image K H) (xs : List I) (kvTail : List K) (unused : List D) :
    recover law s.kv.length s.cell ((run law s xs).kv ++ kvTail)
      (((records law s xs).map Prod.snd) ++ unused) xs.length = some (run law s xs) := by
  have kvSize : s.kv.length + xs.length = (run law s xs).kv.length := by
    simp [(fields law s xs).1,records_length]
  have driverSize : xs.length = ((records law s xs).map Prod.snd).length := by simp [records_length]
  unfold recover
  rw [ite_eq_left (by simp [kvSize,records_length]),kvSize,List.take_left,driverSize,List.take_left,
      ← (fields law s xs).2]

/-- A command can finish past the requested cut. Reading KV at the cut
    and replaying the exact driver prefix restores the serial image there. -/
theorem recover_at_cut (s : Image K H) (before after : List I) :
    recover law s.kv.length s.cell (run law s (before ++ after)).kv
      ((records law s (before ++ after)).map Prod.snd) before.length =
    some (run law s before) := by
  have splitRun : run law s (before ++ after) = run law (run law s before) after := by
    simp [run,List.foldl_append]
  rw [splitRun,(fields law (run law s before) after).1,joined_records,List.map_append]
  exact recover_prefix law s before _ _

/-- A later retained anchor skips all earlier recurrent updates. Its replay
    consumes exactly the intervening drivers from the same physical record. -/
theorem recover_from_anchor (s : Image K H) (earlier replay later : List I) :
    let anchor := run law s earlier
    let span := earlier ++ (replay ++ later)
    recover law anchor.kv.length anchor.cell (run law s span).kv
      (((records law s span).map Prod.snd).drop earlier.length) replay.length =
    some (run law s (earlier ++ replay)) := by
  dsimp only
  rw [joined_records law s earlier (replay ++ later),List.map_append]
  have n : ((records law s earlier).map Prod.snd).length = earlier.length := by
    simp [records_length]
  rw [← n,List.drop_left]
  simpa [run,List.foldl_append] using recover_at_cut law (run law s earlier) replay later

/-- A terminal snapshot can destroy the information needed at an earlier
    cut, even with the entire token log and all KV available to the reader. -/
private def eraseLaw : Law Bool Nat Nat Bool where
  project _ i := (0,i)
  update h keep := if keep then h else 0

theorem terminal_image_insufficient :
    ¬ ∃ decode : Image Nat Nat → List Bool → Image Nat Nat, ∀ h : Nat,
      decode (run eraseLaw ⟨[],h⟩ [true,false]) [true,false] =
        run eraseLaw ⟨[],h⟩ [true] := by
  rintro ⟨decode,ok⟩
  have a := ok 0
  have b := ok 1
  change decode ⟨[0,0],0⟩ [true,false] = ⟨[0],0⟩ at a
  change decode ⟨[0,0],0⟩ [true,false] = ⟨[0],1⟩ at b
  have impossible := congrArg Image.cell (a.symm.trans b)
  contradiction

open EngineRefinement in
/-- Hand the recovered image to the current admitted suffix. Execution and
    observation may use the entire hybrid state. The backend supplies its
    ordinary representation relation for the image actually installed. -/
theorem resumed_plan [DecidableEq O] (s : Image K H) (before : List I)
    (restored : Image K H) (physicalKV : List K) (physicalDrivers : List D)
    (kvPrefix : ∃ tail, physicalKV = (run law s before).kv ++ tail)
    (driverPrefix : ∃ tail, physicalDrivers = (records law s before).map Prod.snd ++ tail)
    (installed : recover law s.kv.length s.cell physicalKV physicalDrivers before.length = some restored)
    (db : Registry W O E (Image K H) N) (spec : ModelSpec O) (rs : List (Region O E))
    (p : Plan O E) (ok : admit db spec rs = some p) (source : W → Image K H → Image K H)
    (lowering : ∀ w r, db.loaded spec.binding w →
      source w r = spec.schedule.foldl (db.reference spec.binding w) r)
    (w : W) (loaded : db.loaded spec.binding w) (native : N)
    (related : db.related spec.binding w restored native) :
    db.observeReference spec.binding w (source w (run law s before)) =
      db.observeNative spec.binding w (p.regions.foldl (fun t r => db.execute spec.binding w t r.entry) native) := by
  obtain ⟨_,kv⟩ := kvPrefix
  obtain ⟨_,drivers⟩ := driverPrefix
  rw [kv,drivers,recover_prefix] at installed
  cases installed
  exact from_model_spec db spec rs p ok source lowering w loaded _ native related

#print axioms recover_from_anchor
#print axioms terminal_image_insufficient
#print axioms resumed_plan
end Kontinuum.HybridCheckpoint
