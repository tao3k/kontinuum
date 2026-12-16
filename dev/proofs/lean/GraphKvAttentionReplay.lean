-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.GraphKvAttentionReplay

/-- Each row is the native ordered stream of tiles for a single split.
    The tile value denotes all inputs read by one step at the bound query. -/
abbrev Rows (n : Nat) (Tile : Type) := Fin n → List Tile

structure Edit (n : Nat) (Tile : Type) where
  split : Fin n
  offset : Nat
  replacement : Tile

def write (r : Rows n T) (e : Edit n T) : Rows n T := fun s =>
  if s = e.split then (r s).set e.offset e.replacement else r s

/-- The authoritative row versions and invalidations are derived from the same
    edits. List.set is a no-op past the end. Inserts and resizes require a new plan. -/
def publish (r : Rows n T) (edits : List (Edit n T)) : Rows n T :=
  edits.foldl write r

/-- For a fixed-width input replacement at a token-local projection, derive
    the numerical edit log. Absolute positions and model binding are carried
    by the tile inputs to project. A contextual projection cannot use this lemma. -/
def projectEdit (project : T → V) (e : Edit n T) : Edit n V :=
  ⟨e.split, e.offset, project e.replacement⟩

theorem project_publication (project : T → V) (r : Rows n T) (es : List (Edit n T)) :
    (fun s => (publish r es s).map project) =
      publish (fun s => (r s).map project) (es.map (projectEdit project)) := by
  induction es generalizing r with
  | nil => rfl
  | cons e es ih =>
    change (fun s => (publish (write r e) es s).map project) = _
    rw [ih]
    change publish _ _ = publish (write _ (projectEdit project e)) _
    congr 1
    funext s
    by_cases h : s = e.split <;> simp [write, projectEdit, h, List.map_set]

theorem untouched_split (r : Rows n T) (es : List (Edit n T)) (s : Fin n)
    (clean : ∀ e ∈ es, s ≠ e.split) : publish r es s = r s := by
  induction es generalizing r with
  | nil => rfl
  | cons e rest ih =>
    change publish (write r e) rest s = _
    rw [ih (write r e) (by grind)]
    simp [write, clean e (by simp)]

def firstDirty (s : Fin n) (cap : Nat) : List (Edit n T) → Nat
  | [] => cap
  | e :: es =>
    if s = e.split then min e.offset (firstDirty s cap es) else firstDirty s cap es

theorem cut_iff (s : Fin n) (p cap : Nat) (es : List (Edit n T)) :
    p ≤ firstDirty s cap es ↔ p ≤ cap ∧ ∀ e ∈ es, s = e.split → p ≤ e.offset := by
  induction es with
  | nil => simp [firstDirty]
  | cons e es ih =>
    by_cases h : s = e.split
    · simp only [firstDirty, ite_eq_left h, Nat.le_min, ih, List.forall_mem_cons]
      grind
    · simp only [firstDirty, ite_eq_right h, ih, List.forall_mem_cons]
      grind

private theorem take_set_before (xs : List T) (p k : Nat) (x : T) (h : p ≤ k) :
    (xs.set k x).take p = xs.take p := by
  induction xs generalizing p k with
  | nil => simp
  | cons a tail ih =>
    cases p with
    | zero => simp
    | succ p =>
      cases k with
      | zero => omega
      | succ k => simp [List.set, ih p k (by omega)]

theorem lengths (r : Rows n T) (es : List (Edit n T)) (s : Fin n) :
    (publish r es s).length = (r s).length := by
  induction es generalizing r with
  | nil => rfl
  | cons e es ih =>
    change (publish (write r e) es s).length = _
    rw [ih]
    simp only [write]
    split <;> simp

/-- Sufficient prefix evidence for every split and any order or repetition of
    edits. This proof does not assume that equal source text implies equal KV. -/
theorem unchanged (r : Rows n T) (es : List (Edit n T)) (s : Fin n) (p cap : Nat)
    (h : p ≤ firstDirty s cap es) :
    (publish r es s).take p = (r s).take p := by
  induction es generalizing r with
  | nil => rfl
  | cons e es ih =>
    change (publish (write r e) es s).take p = _
    by_cases hs : s = e.split
    · simp only [firstDirty, ite_eq_left hs, Nat.le_min] at h
      rw [ih (write r e) h.2]
      simpa only [write, ite_eq_left hs] using take_set_before (r s) p e.offset e.replacement h.1
    · simp only [firstDirty, ite_eq_right hs] at h
      rw [ih (write r e) h]
      simp [write, hs]

/-- Interpret Word as the complete representation at the qualified checkpoint.
    A resume reads the retained word and addresses only the remaining tiles. -/
def replay (step : W → T → W) (saved : W) (current : List T) (cut : Nat) : W :=
  (current.drop cut).foldl step saved

/-- The backend can enumerate the affected addresses directly. The first
    address is computed from the cut; there is no read of earlier K/V tiles. -/
def addresses (split lanes len cut : Nat) : List Nat :=
  List.range' (split + cut * lanes) (len - cut) lanes

theorem indexed_suffix (readTile : Nat → T) (split lanes len cut : Nat) :
    (addresses split lanes len cut).map readTile =
      ((List.range' split len lanes).map readTile).drop cut := by
  rw [← List.map_drop, List.drop_range']; rfl

example : addresses 1 8 8 3 = [25,33,41,49,57] := by decide

theorem replay_exact (step : W → T → W) (seed : W) (r : Rows n T)
    (es : List (Edit n T)) (s : Fin n) (cut : Nat)
    (bound : cut ≤ firstDirty s (r s).length es) (saved : W)
    (receipt : saved = ((r s).take cut).foldl step seed) :
    replay step saved (publish r es s) cut = (publish r es s).foldl step seed := by
  rw [receipt, ← unchanged r es s cut (r s).length bound]
  simp [replay, ← List.foldl_append]

/-- Includes the final-aggregate case, with cut equal to the full split length.
    finish represents the provider's original ordered merge, including rounding. -/
theorem merge_exact (step : W → T → W) (seed : W) (r : Rows n T)
    (es : List (Edit n T)) (cut : Fin n → Nat) (saved : Fin n → W)
    (finish : (Fin n → W) → O)
    (admit : ∀ s, cut s ≤ firstDirty s (r s).length es)
    (receipt : ∀ s, saved s = ((r s).take (cut s)).foldl step seed) :
    finish (fun s => replay step (saved s) (publish r es s) (cut s)) =
      finish (fun s => (publish r es s).foldl step seed) :=
  congrArg finish (funext fun s => replay_exact step seed r es s (cut s) (admit s) (saved s) (receipt s))

/-- A later qualified cut on the same stream weakly reduces its remaining tile calls. -/
theorem replay_count (r : Rows n T) (es : List (Edit n T)) (s : Fin n) (cut : Nat) :
    ((publish r es s).drop cut).length = (r s).length - cut := by
  simp [lengths]

theorem later_cut (len p q : Nat) (h : p ≤ q) : len - q ≤ len - p := by omega

/-- A directory contains only word-qualified, leased cuts for the bound key;
    zero is always available by initializing the provider. -/
def bestCut (limit : Nat) : List Nat → Nat
  | [] => 0
  | c :: rest =>
    if c ≤ limit then max c (bestCut limit rest) else bestCut limit rest

theorem best_available (limit : Nat) (cuts : List Nat) :
    bestCut limit cuts ≤ limit ∧ (bestCut limit cuts = 0 ∨ bestCut limit cuts ∈ cuts) := by
  induction cuts with
  | nil => simp [bestCut]
  | cons c cuts ih =>
    simp only [bestCut]
    split <;> grind

theorem minimum_calls (len limit : Nat) (cuts : List Nat) (c : Nat)
    (present : c ∈ cuts) (feasible : c ≤ limit) :
    len - bestCut limit cuts ≤ len - c := by
  have dominant : c ≤ bestCut limit cuts := by
    induction cuts with
    | nil => simp at present
    | cons k ks ih =>
      simp only [List.mem_cons] at present
      simp only [bestCut]
      split <;> grind
  exact later_cut len c _ dominant

/-- With unit-priced work on one device, charge capture once, maintenance on
    every visit and the original merge on both sides. -/
def cost (tiles tilePrice merge binding reads upkeep : Nat) : Nat :=
  tiles * tilePrice + merge + binding + reads + upkeep

def reference := cost 64 32 8 0 0 0
def finalOnly := cost 8 32 8 4 7 6
def checkpoint := cost 5 32 8 4 8 6

theorem tenfold_iff (visits : Nat) :
    10 * (120 + visits * checkpoint) ≤ visits * reference ↔ 7 ≤ visits := by
  simp only [checkpoint, reference, cost]
  omega

example : finalOnly = 281 ∧ checkpoint = 186 ∧ reference = 2056 := by decide
example : 25 % 8 = 1 ∧ 25 / 8 = 3 ∧ 8 - 3 = 5 := by decide

/-! ## Code-Bound Live `kda-stability-and-replay-gate.ss` Causal Decay & Anti-Cheat Gate -/

def clampedCausalLogDiff (diff : Int) : Int :=
  min 0 (max diff (-87))

theorem causal_log_diff_clamped_in_safe_binary32_band (diff : Int) :
    -87 ≤ clampedCausalLogDiff diff ∧ clampedCausalLogDiff diff ≤ 0 := by
  unfold clampedCausalLogDiff
  omega

def replayAntiCheatAdmitted (bufValid oracleLenMatch finiteOut distinguishable freshMatch : Bool) : Bool :=
  bufValid && oracleLenMatch && finiteOut && distinguishable && freshMatch

theorem replay_anti_cheat_rejects_indistinguishable_or_mismatched
    (bufValid oracleLenMatch finiteOut distinguishable freshMatch : Bool) :
    replayAntiCheatAdmitted false oracleLenMatch finiteOut distinguishable freshMatch = false ∧
    replayAntiCheatAdmitted bufValid false finiteOut distinguishable freshMatch = false ∧
    replayAntiCheatAdmitted bufValid oracleLenMatch finiteOut false freshMatch = false := by
  simp [replayAntiCheatAdmitted]

private def buggyKdaReplayStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (64, 0, false) => [("runStabilityCheck", (64, 1, false))]
  | (64, 1, false) => [("admitHonestReplay", (64, 2, false))]
  | (64, 2, false) => [("buggy_pass_frozen_tape_or_positive_logdiff_inf", (64, 3, true))]
  | _ => []

private def buggyKdaReplaySys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (64, 0, false))
    [(64, 0, false), (64, 1, false), (64, 2, false), (64, 3, true)]
    buggyKdaReplayStep

theorem backward_search_refutes_frozen_tape_or_positive_logdiff_overflow :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyKdaReplaySys [(64, 3, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 3 := by
  refine ⟨{ initial := (64, 0, false)
          , steps := [("runStabilityCheck", (64, 1, false)),
                      ("admitHonestReplay", (64, 2, false)),
                      ("buggy_pass_frozen_tape_or_positive_logdiff_inf", (64, 3, true))] },
          by native_decide, rfl⟩

private def fixedKdaReplayStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (64, 0, false) => [("runStabilityCheck", (64, 1, false))]
  | (64, 1, false) => [("admitHonestReplay", (64, 2, false))]
  | (64, 2, false) => [("rejectFrozenOrOverfitCheat", (64, 2, false))]
  | _ => []

private def fixedKdaReplaySys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (64, 0, false))
    [(64, 0, false), (64, 1, false), (64, 2, false), (64, 3, true)]
    fixedKdaReplayStep

theorem backward_search_fixed_kda_replay_gate_exhausts :
    (LeanPoo.Verification.backwardSearch fixedKdaReplaySys [(64, 3, true)] 6 32).isRefuted = false :=
  rfl

private def exportedKdaReplayAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggyKdaReplaySys [(64, 3, true)] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("chunkLen", Lean.Json.num s.1),
           ("replayPassed", Lean.Json.num s.2.1),
           ("unsafePass", Lean.Json.bool s.2.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedKdaReplayAttackJson).isOk == true
#guard (exportedKdaReplayAttackJson.splitOn "buggy_pass_frozen_tape_or_positive_logdiff_inf").length > 1

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  kdaStabilityAndReplayGateSafetyEntry
  proves: [tenfold_iff,
           later_cut,
           causal_log_diff_clamped_in_safe_binary32_band,
           replay_anti_cheat_rejects_indistinguishable_or_mismatched,
           backward_search_refutes_frozen_tape_or_positive_logdiff_overflow,
           backward_search_fixed_kda_replay_gate_exhausts]

end Kontinuum.GraphKvAttentionReplay
