-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import SpeculativeWinnerPage

namespace Kontinuum.FlashTileVersions

/-- Complete encoded word at a scalar token-major read. The seed includes the
    physical padding of this very page generation before its first write. -/
def image (seed projected : Nat → Word) (start last i : Nat) :=
  if start ≤ i ∧ i ≤ last then projected i else seed i

def gathered (seed projected : Nat → Word) (start q last : Nat) (saved : Nat → Bool) (i : Nat) :=
  if q < i ∧ saved i then seed i else image seed projected start last i

def mustCut (w : Nat) (saved : Nat → Bool) (prev : Nat) : Bool :=
  decide (prev/w = (prev+1)/w) && !saved (prev+1)

/-- A contiguous scatter-before-read phase, after all earlier phases. A
    staged current word can alias an *inactive* physical operand. -/
theorem phase_reads_serial (seed projected : Nat → Word) (saved : Nat → Bool)
    {w start q last i : Nat} (valid : start ≤ q ∧ q ≤ last)
    (staged : i/w ≤ q/w)
    (cuts : ∀ j, q ≤ j → j < last → mustCut w saved j = false) :
    gathered seed projected start q last saved i = image seed projected start q i := by
  by_cases future : q < i
  · by_cases within : i ≤ last
    · have before : q ≤ i-1 := by omega
      have a := Nat.div_le_div_right (c := w) before
      have b := Nat.div_le_div_right (c := w) (show i-1 ≤ i by omega)
      have page : (i-1)/w = i/w := by omega
      have succ : i-1+1=i := by omega
      have h := cuts (i-1) before (by omega)
      simp [mustCut,succ,page] at h
      simp [gathered,image,future,h,Nat.not_le.mpr future]
    · simp [gathered,image,within,Nat.not_le.mpr future]
  · have eq : i ≤ q := by omega
    have past : i ≤ last := by omega
    simp [gathered,image,future,eq,past]

/-- A failing adjacent edge already distinguishes the two full word vectors
    with one changed encoded word. This necessity is for operand equality. -/
theorem missing_word (w p : Nat) (saved : Nat → Bool) (bad : mustCut w saved p = true) :
    (p+1)/w = p/w ∧
    gathered (fun _ => false) (fun _ => true) p p (p+1) saved (p+1) ≠
      image (fun _ => false) (fun _ => true) p p (p+1) := by
  simp [mustCut] at bad
  exact ⟨bad.1.symm, by simp [gathered,image,bad.2]⟩

/-- Exact criterion on a whole phase. Even a two-valued word domain detects
    every uncovered edge, independently of the words from other phases. -/
theorem phase_iff {w start first last : Nat} (saved : Nat → Bool) (started : start ≤ first) :
    (∀ q, first ≤ q → q ≤ last → ∀ i, i/w ≤ q/w → ∀ seed projected : Nat → Bool,
      gathered seed projected start q last saved i = image seed projected start q i) ↔
    (∀ j, first ≤ j → j < last → mustCut w saved j = false) := by
  constructor
  · intro exactWords j lo hi
    cases h : mustCut w saved j with
    | false => rfl
    | true =>
      have bad := h
      simp [mustCut] at bad
      have ordered : (j+1)/w ≤ j/w := by omega
      have mismatch := exactWords j lo (by omega) (j+1) ordered (fun _ => false) (fun _ => true)
      simp [gathered,image,bad.2,show start ≤ j+1 by omega,show j+1 ≤ last by omega] at mismatch
      omega
  · intro cuts q lo hi i physical seed projected
    exact phase_reads_serial seed projected saved ⟨by omega,hi⟩ physical
      (fun j qj jl => cuts j (by omega) jl)

/-- The observable can run any deterministic helper over these *ordered*
    physical operands, including an implementation that propagates NaNs. -/
theorem same_observation (run : List Word → Result) (positions : List Nat)
    (seed projected : Nat → Word) (saved : Nat → Bool) {w start q last : Nat}
    (valid : start ≤ q ∧ q ≤ last) (footprint : ∀ i ∈ positions, i/w ≤ q/w)
    (cuts : ∀ j, q ≤ j → j < last → mustCut w saved j = false) :
    run (positions.map (gathered seed projected start q last saved)) =
    run (positions.map (image seed projected start q)) := by
  apply congrArg run
  exact List.map_congr_left fun i hi => phase_reads_serial seed projected saved valid (footprint i hi) cuts

/-- start .. start+n are the admitted input positions. A cut at edge i
    separates the queries at i and i+1 in this layer. -/
def edges (take : Nat → Bool) (start : Nat) : Nat → Nat
  | 0 => 0
  | n+1 => edges take start n + (if take (start+n) then 1 else 0)

theorem minimum_cuts (w start n : Nat) (saved cuts : Nat → Bool)
    (safe : ∀ i, start ≤ i → i < start+n → mustCut w saved i = true → cuts i = true) :
    edges (mustCut w saved) start n ≤ edges cuts start n := by
  induction n with
  | zero => simp [edges]
  | succ n ih =>
    have prev := ih (fun i lo hi => safe i lo (by omega))
    have last := safe (start+n) (by omega) (by omega)
    simp only [edges]
    cases a : mustCut w saved (start+n) <;> cases b : cuts (start+n) <;> simp_all <;> omega

theorem geometric_count (w start n : Nat) (_hw : 0 < w) :
    edges (mustCut w (fun _ => false)) start n + (start+n)/w = n + start/w := by
  induction n with
  | zero => simp [edges]
  | succ n ih =>
    simp only [edges, Nat.add_succ]
    have step := Nat.succ_div (a := start+n) (b := w)
    by_cases d : w ∣ start+n+1 <;> simp [d] at step <;>
      simp [mustCut,step,Nat.succ_eq_add_one] <;> omega

/-- A prepared winner's logical word law is sufficient strictly below the
    cursor. On the exclusive first append the pending write replaces cursor.
    Restore the *actual* differing later words of its last read tile. -/
def repair (candidate seed : Nat → Word) (w cursor : Nat) (i : Nat) :=
  if cursor < i ∧ i/w = cursor/w then seed i else candidate i

def appendAt (state : Nat → Word) (cursor : Nat) (word : Word) (i : Nat) :=
  if i = cursor then word else state i

theorem ordinary_successor_operands
    (b : SpeculativeWinnerPage.Buffers Word) (seed : Nat → Word)
    (w start common kept : Nat) (right : Bool) (word : Word) (i : Nat)
    (hw : 0 < w) (accepted : kept ≤ common+1) (read : i/w ≤ (start+kept)/w) :
    let cursor := start+kept
    let old := SpeculativeWinnerPage.ordinary b w start common kept right
    let source := fun j => if j < cursor then SpeculativeWinnerPage.overlay b start (start+common) right j else seed j
    appendAt (repair old seed w cursor) cursor word i = appendAt source cursor word i := by
  dsimp only
  by_cases earlier : i < start+kept
  · have ok := SpeculativeWinnerPage.published_view b w start common kept i right hw accepted earlier
    simp [appendAt,repair,earlier,Nat.ne_of_lt earlier,Nat.not_lt.mpr (Nat.le_of_lt earlier),ok]
  · by_cases same : i = start+kept
    · simp [appendAt,same]
    · have later : start+kept < i := by omega
      have bound := Nat.div_le_div_right (c := w) (Nat.le_of_lt later)
      have page : i/w = (start+kept)/w := by omega
      simp [appendAt,repair,same,earlier,later,page]

/-- If a differing future lane is left intact, the ordinary first append
    cannot match the reference operand vector. -/
theorem necessary_successor_repair (actual seed : Nat → Word) (cursor i : Nat) (word : Word)
    (future : cursor < i) (diff : actual i ≠ seed i) :
    appendAt actual cursor word i ≠ appendAt seed cursor word i := by
  simpa [appendAt, Nat.ne_of_gt future] using diff

#print axioms phase_iff
#print axioms same_observation
#print axioms phase_reads_serial
#print axioms minimum_cuts
#print axioms geometric_count
#print axioms ordinary_successor_operands
end Kontinuum.FlashTileVersions
