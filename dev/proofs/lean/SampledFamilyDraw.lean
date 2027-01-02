-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import SampledHeadLowering
import ContinuationTreeContract.SamplingPolicyAndCowBranchSafety

namespace Kontinuum.SampledFamilyDraw
open BranchSampling SampledHead MaskedHead

/-- The physical buffer contains hi followed by lo. The serial sampler
    assigns intervals to lo followed by hi. Only an accepted rank is moved. -/
def physicalRank (lo hi u : Nat) := if u < lo then hi + u else u - lo

theorem physical_pick (lo hi : List Bin) (u : Nat) (inside : u < total lo + total hi) :
    pick (hi ++ lo) (physicalRank (total lo) (total hi) u) = pick (lo ++ hi) u := by
  rw [pick_append, pick_append]
  by_cases h : u < total lo
  · simp [physicalRank, h, show ¬total hi + u < total hi by omega]
  · simp [physicalRank, h, show u - total lo < total hi by omega]

private theorem appended (a b : List Bin) : total (a ++ b) = total a + total b := by
  induction a with
  | nil => simp [total]
  | cons x xs ih => simp [total,ih,Nat.add_assoc]

def ringDraw (lo hi : List Bin) (R : Nat) (tapes : Nat → Nat → Fin R) (r : Frozen) :=
  evaluate (fun u => pick (hi ++ lo) (physicalRank (total lo) (total hi) u))
    (total lo + total hi) R tapes r

theorem private_draw (lo hi : List Bin) (R : Nat) (tapes : Nat → Nat → Fin R) (r : Frozen) :
    ringDraw lo hi R tapes r = evaluate (pick (lo ++ hi)) (total (lo ++ hi)) R tapes r := by
  unfold ringDraw evaluate
  rw [appended]
  split
  · rfl
  · cases hd : draw R (total lo + total hi) (tapes r.owner.live.stream) r.owner.live.cursor r.fuel with
    | pending c => rfl
    | ready u c => simp only [physical_pick _ _ _ (ready_bounds _ _ _ _ _ _ _ hd).2.2]

/-- Compute dense-table masses once per certified equivalence class. Each
    consumer can use a distinct row, original wait, fuel and random stream.
    The read witness is pointwise on the *actual eligible projection words*;
    a prefix, equal family ID, or equal sampling policy cannot establish it. -/
theorem shared_head (p : Profile h) (src dst : Row h) (pol : TablePolicy)
    (mask other : Nat → Bool) (lo hi : List Bin)
    (built : lo ++ hi = dense p src pol mask)
    (sameMask : ∀ t, t < p.rows → mask t = other t)
    (reads : ∀ t, t < p.rows → mask t = true →
      logicalWord p src t = logicalWord p dst t)
    (R : Nat) (tapes : Nat → Nat → Fin R) (consumer : Frozen) :
    ringDraw lo hi R tapes consumer =
      evaluate (pick (dense p dst pol other)) (total (dense p dst pol other)) R tapes consumer := by
  have select (row : Row h) (pred : Nat → Bool) (ts : List Nat) :
      ((ts.map (fun t => (t,pol.level (logicalWord p row t)))).filter (fun x => pred x.1)) =
      (ts.filter pred).map (fun t => (t,pol.level (logicalWord p row t))) := by
    induction ts with
    | nil => rfl
    | cons t ts ih => cases ht : pred t <;> simp [ht,ih]
  have masks : (List.range p.rows).filter mask = (List.range p.rows).filter other :=
    List.filter_congr (fun t ht => sameMask t (List.mem_range.mp ht))
  have scores : ((List.range p.rows).filter mask).map (fun t => (t,pol.level (logicalWord p src t))) =
      ((List.range p.rows).filter other).map (fun t => (t,pol.level (logicalWord p dst t))) := by
    rw [← masks]
    apply List.map_congr_left
    intro t ht
    obtain ⟨within,allow⟩ := List.mem_filter.mp ht
    rw [reads t (List.mem_range.mp within) allow]
  have mass : dense p src pol mask = dense p dst pol other := by
    simp only [dense,select,scores]
  rw [private_draw,built,mass]

/-- Connect the reusable head to the existing independently checked
    packed-weight, mask, table and graph lowering. No dense row is required
    as a runtime input to the certificate. -/
theorem physical_producer {h} (p : Profile h) (pol : TablePolicy) (maskPort : Nat)
    (decode : Word → Nat) (lut : PackedTable) (tableOK : LoadedTable lut pol.masses)
    (ok : legalGather p pol.key maskPort = true) (owner : Branch)
    (i : Issued p maskPort decode lut pol owner) (lo hi : List Bin)
    (layout : lo ++ hi = (sparse p i.row decode lut i.ids i.widths).flatten) :
    lo ++ hi = dense p i.row pol i.mask.semantic ∧ i.mask.key = (i.row.binding,owner.wait,maskPort) := by
  obtain ⟨key,eqn⟩ := from_projection p i.row pol maskPort decode lut tableOK i.levels
    i.mask i.ids i.widths ok i.binding i.receipt i.weights
  exact ⟨layout.trans eqn,i.owns ▸ key⟩

def shifted (d : Nat) (x : Level) : Level := (x.1,x.2 + d)

/-- Restrict the union-of-IDs score image to the consumer before taking its
    peak. No condition is needed on scores outside this consumer's mask. -/
theorem subset_from_union (ids : List Nat) (shared serial : Nat → Nat) (table : List Nat)
    (covered : ∀ t ∈ ids, shared t = serial t) :
    let bins := fun (f : Nat → Nat) =>
      let xs := ids.map (fun t => (t,f t))
      xs.map (bin table (peak xs))
    bins shared = bins serial := by
  have image : ids.map (fun t => (t,shared t)) = ids.map (fun t => (t,serial t)) := by
    apply List.map_congr_left
    intro t ht
    rw [covered t ht]
  simp only [image]

private theorem shifted_peak (d : Nat) (x : Level) (xs : List Level) :
    peak ((x :: xs).map (shifted d)) = peak (x :: xs) + d := by
  induction xs generalizing x with
  | nil => simp [peak,shifted]
  | cons y ys ih =>
    change max (x.2 + d) (peak ((y :: ys).map (shifted d))) = max x.2 (peak (y :: ys)) + d
    rw [ih]
    omega

/-- A provider may also qualify a common additive offset in integer level
    space. Compare the expression and offset law before sharing the head. -/
theorem offset_masses (table : List Nat) (xs : List Level) (d : Nat) :
    (xs.map (shifted d)).map (bin table (peak (xs.map (shifted d)))) =
    xs.map (bin table (peak xs)) := by
  cases xs with
  | nil => rfl
  | cons x xs =>
    rw [shifted_peak,List.map_map]
    apply List.map_congr_left
    intro y _
    simp [bin,shifted,show peak (x::xs)+d-(y.2+d) = peak (x::xs)-y.2 by omega]

/-- A reservation covers a mass precisely if a word in this *particular*
    immutable preview accepts. The draw still uses the first accepting word. -/
theorem preview_iff (R M : Nat) (w : Nat → Fin R) (start fuel : Nat) :
    (∃ u c, draw R M w start fuel = .ready u c) ↔
    ∃ i < fuel, (w (start+i)).val < R/M*M := by
  induction fuel generalizing start with
  | zero => simp [draw]
  | succ n ih =>
    simp only [draw]
    split
    · rename_i hit
      exact ⟨fun _ => ⟨0,by omega,by simpa using hit⟩,fun _ => ⟨_,_,rfl⟩⟩
    · rename_i miss
      rw [ih]
      constructor
      · rintro ⟨i,hi,hit⟩
        exact ⟨i+1,by omega,by simpa [Nat.add_assoc,Nat.add_left_comm,Nat.add_comm] using hit⟩
      · rintro ⟨i,hi,hit⟩
        cases i with
        | zero => simp at hit; omega
        | succ i =>
          exact ⟨i,by omega,by simpa [Nat.add_assoc,Nat.add_left_comm,Nat.add_comm] using hit⟩

/-- A checked reachable total attaining the smallest cut gives a sharp
    all-totals certificate, including correlated, non-interval supports. -/
theorem support_certificate (R : Nat) (support : Nat → Prop) (worst : Nat)
    (member : support worst) (least : ∀ m, support m → R/worst*worst ≤ R/m*m)
    (w : Nat → Fin R) (start fuel : Nat) :
    (∀ m, support m → ∃ u c, draw R m w start fuel = .ready u c) ↔
    ∃ i < fuel, (w (start+i)).val < R/worst*worst := by
  constructor
  · exact fun all => (preview_iff ..).mp (all worst member)
  · rintro ⟨i,hi,hit⟩ m hm
    exact (preview_iff ..).mpr ⟨i,hi,Nat.lt_of_lt_of_le hit (least m hm)⟩

private theorem worst_cut (R : Nat) (positive : 0 < R) : R/(R/2+1)*(R/2+1) = R/2+1 := by
  have one : R / (R/2+1) = 1 := Nat.div_eq_of_lt_le (by omega) (by omega)
  simp [one]

theorem all_totals (R : Nat) (positive : 0 < R) (w : Nat → Fin R) (start fuel : Nat) :
    (∀ m, 0 < m ∧ m ≤ R → ∃ u c, draw R m w start fuel = .ready u c) ↔
    ∃ i < fuel, (w (start+i)).val < R/2+1 := by
  rw [← worst_cut R positive]
  apply support_certificate
  · omega
  · intro m ⟨pos,bound⟩
    rw [worst_cut R positive]
    have divPos : 1 ≤ R/m := (Nat.le_div_iff_mul_le pos).mpr (by simpa)
    have mLe : m ≤ R/m*m := by simpa using Nat.mul_le_mul_right m divPos
    have parts : R/m*m + R%m = R := by simpa [Nat.mul_comm] using Nat.div_add_mod R m
    have remLt := Nat.mod_lt R pos
    omega

-- Same positive masses. A general permutation need not be repairable by ANY rotation.
example : ∀ k : Fin 3, ∃ u : Fin 3,
    pick [(1,1),(0,1),(2,1)] ((u.val+k.val)%3) ≠ pick [(0,1),(1,1),(2,1)] u.val := by decide

private def forkRow (wait stream : Nat) : Frozen :=
  let pt : Point := ⟨stream,0,0,[]⟩
  retained ⟨wait,pt,pt⟩ [] 2

private def forkWords (stream atWord : Nat) : Fin 8 :=
  if stream = 11 then (if atWord = 0 then 7 else 0) else 5

/-- The old key can correctly merge a pure read on these inputs. Extending
    its result to a sampled token and cursor cannot satisfy both branches. -/
theorem full_key_counterexample :
    let k : ContinuationTreeContract.ContinuationMergeKey :=
      ⟨1,[7,8],.pureReadOnly,3,18,.batchInvariant0ULP⟩
    ContinuationTreeContract.canMerge k k = true ∧
    ringDraw [(0,2)] [(193,4)] 8 forkWords (forkRow 1 11) = .chosen 0 2 ∧
    ringDraw [(0,2)] [(193,4)] 8 forkWords (forkRow 2 22) = .chosen 193 1 := by decide

end Kontinuum.SampledFamilyDraw
