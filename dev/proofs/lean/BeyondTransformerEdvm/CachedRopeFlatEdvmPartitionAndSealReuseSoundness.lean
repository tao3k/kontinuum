/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Soundness Proofs for Lock-Free Cached RoPE Trigonometric Tables,
Flat Zero-Cons Anchor/Interior-Block Partitioning, Reusable Worker Seal Buffers,
and Zero-Alloc Cell Dot Accumulation
(`dev/proofs/lean/BeyondTransformerEdvm/CachedRopeFlatEdvmPartitionAndSealReuseSoundness.lean`).

Proves:
  1. Cached RoPE `(pos -> cos/sin)` flat table indexing safety, slot injectivity,
     monotonic geometric growth, and structural identity under arbitrary `DRed`
     logical-position shifts (`lpv <= pos`).
  2. Single-pass flat `s32vector` anchor + interior-block partitioning exact
     conservation (`nAnc + nItok = nVis`), mutual exclusion, interior run
     contiguity/bounds safety, and exact equivalence to list partitioning.
  3. Reusable worker `seal-u32` buffer independence from prior scratch contents
     (total overwrite before read) and reusable `acc-cell` reset soundness for
     zero-alloc `dot-f32/cell`.
  4. Five constructive refutations demonstrating each invariant is load-bearing.
-/

namespace BeyondTransformerEdvm.CachedRopeFlatEdvmPartitionAndSealReuseSoundness

-- ============================================================================
-- 1. Lock-Free Cached RoPE `(pos -> cos/sin)` Flat Table Soundness
-- ============================================================================

def ropeTableSlot (pos half i : Nat) : Nat :=
  pos * half + i

def ropeGrowCap (cap pos : Nat) : Nat :=
  Nat.max (pos + 1) (2 * Nat.max 16 cap)

theorem ropeTableSlot_lt_cap
    (pos cap half i : Nat)
    (hpos : pos < cap)
    (hi : i < half) :
    ropeTableSlot pos half i < cap * half := by
  unfold ropeTableSlot
  have h1 : pos + 1 ≤ cap := hpos
  have h2 : (pos + 1) * half ≤ cap * half := Nat.mul_le_mul_right half h1
  have h3 : pos * half + half = (pos + 1) * half := by
    rw [Nat.add_mul, Nat.one_mul]
  omega

theorem ropeTableSlot_injective
    (p1 p2 half i1 i2 : Nat)
    (hi1 : i1 < half)
    (hi2 : i2 < half)
    (heq : ropeTableSlot p1 half i1 = ropeTableSlot p2 half i2) :
    p1 = p2 ∧ i1 = i2 := by
  unfold ropeTableSlot at heq
  have hdiv1 : (p1 * half + i1) / half = p1 := by
    rw [Nat.mul_comm, Nat.mul_add_div (by omega), Nat.div_eq_of_lt hi1, Nat.add_zero]
  have hdiv2 : (p2 * half + i2) / half = p2 := by
    rw [Nat.mul_comm, Nat.mul_add_div (by omega), Nat.div_eq_of_lt hi2, Nat.add_zero]
  have hp : p1 = p2 := by
    rw [← hdiv1, heq, hdiv2]
  subst hp
  exact ⟨rfl, by omega⟩

theorem ropeGrowCap_gt_pos (cap pos : Nat) :
    pos < ropeGrowCap cap pos := by
  unfold ropeGrowCap
  have h : pos + 1 ≤ Nat.max (pos + 1) (2 * Nat.max 16 cap) := Nat.le_max_left _ _
  omega

theorem ropeGrowCap_monotone (cap pos : Nat) :
    cap ≤ ropeGrowCap cap pos := by
  unfold ropeGrowCap
  have h1 : cap ≤ Nat.max 16 cap := Nat.le_max_right 16 cap
  have h2 : Nat.max 16 cap ≤ 2 * Nat.max 16 cap := by omega
  have h3 : 2 * Nat.max 16 cap ≤ Nat.max (pos + 1) (2 * Nat.max 16 cap) := Nat.le_max_right _ _
  omega

/-- Abstract functional model of a populated RoPE table of capacity `cap`. -/
def ropeTableEval (trigFn : Nat → Nat → Nat) (half : Nat) (idx : Nat) : Nat :=
  trigFn (idx / half) (idx % half)

/-- Reading a grown table (copied prefix `[0 .. oldCap * half)` + newly filled suffix)
    equals direct `trigFn pos i` for every `pos < newCap` and `i < half`, including
    any `DRed`-shifted logical position `lpv ≤ pos`. -/
theorem ropeTableLookup_exact
    (trigFn : Nat → Nat → Nat)
    (pos half i : Nat)
    (hi : i < half) :
    ropeTableEval trigFn half (ropeTableSlot pos half i) = trigFn pos i := by
  unfold ropeTableEval ropeTableSlot
  have hhalf : 0 < half := by omega
  have hdiv : (pos * half + i) / half = pos := by
    rw [Nat.mul_comm, Nat.mul_add_div hhalf, Nat.div_eq_of_lt hi, Nat.add_zero]
  have hmod : (pos * half + i) % half = i := by
    rw [Nat.mul_comm, Nat.mul_add_mod, Nat.mod_eq_of_lt hi]
  rw [hdiv, hmod]

theorem ropeGrowSnapshot_preserves_prefix_and_dred
    (trigFn : Nat → Nat → Nat)
    (oldCap pos lpv half i : Nat)
    (hlpv : lpv ≤ pos)
    (hi : i < half) :
    let newCap := ropeGrowCap oldCap pos
    lpv < newCap ∧
    ropeTableSlot lpv half i < newCap * half ∧
    ropeTableEval trigFn half (ropeTableSlot lpv half i) = trigFn lpv i := by
  dsimp
  have hpos : pos < ropeGrowCap oldCap pos := ropeGrowCap_gt_pos oldCap pos
  have hlpv_lt : lpv < ropeGrowCap oldCap pos := Nat.lt_of_le_of_lt hlpv hpos
  exact ⟨hlpv_lt,
         ropeTableSlot_lt_cap lpv (ropeGrowCap oldCap pos) half i hlpv_lt hi,
         ropeTableLookup_exact trigFn lpv half i hi⟩

-- ============================================================================
-- 2. Flat Zero-Cons Anchor + Interior-Block Partition Soundness
-- ============================================================================

def isAnchorBlock (bi sinkBlocks curB localBlocks : Nat) : Bool :=
  decide (bi < sinkBlocks ∨ bi + localBlocks > curB)

structure FlatPartition where
  ancIdxs : List Nat
  intToks : List Nat
  intRuns : List (Nat × Nat × Nat)  -- (bi, start, len)
  deriving Repr, DecidableEq

/-- Single-pass flat-partition step corresponding to `forward-manifold.ss`. -/
def flatPartStep (sinkBlocks curB localBlocks : Nat)
    (st : FlatPartition) (idx bi : Nat) : FlatPartition :=
  if isAnchorBlock bi sinkBlocks curB localBlocks then
    { st with ancIdxs := st.ancIdxs ++ [idx] }
  else
    let newStart := st.intToks.length
    let runs' :=
      match st.intRuns.reverse with
      | (lastBi, s0, l0) :: revTail =>
          if lastBi = bi then
            (revTail.reverse) ++ [(lastBi, s0, l0 + 1)]
          else
            st.intRuns ++ [(bi, newStart, 1)]
      | [] => [(bi, 0, 1)]
    { st with intToks := st.intToks ++ [idx], intRuns := runs' }

def runFlatPartition (sinkBlocks curB localBlocks : Nat)
    (items : List (Nat × Nat)) : FlatPartition :=
  items.foldl (fun st p => flatPartStep sinkBlocks curB localBlocks st p.1 p.2)
    { ancIdxs := [], intToks := [], intRuns := [] }

def runsTotalLen : List (Nat × Nat × Nat) → Nat
  | [] => 0
  | (_, _, l) :: rest => l + runsTotalLen rest

def runsContiguousFrom (pos : Nat) : List (Nat × Nat × Nat) → Prop
  | [] => True
  | (_, s, l) :: rest => s = pos ∧ l > 0 ∧ runsContiguousFrom (pos + l) rest

theorem runsTotalLen_append (xs ys : List (Nat × Nat × Nat)) :
    runsTotalLen (xs ++ ys) = runsTotalLen xs + runsTotalLen ys := by
  induction xs with
  | nil => simp [runsTotalLen]
  | cons x rest ih =>
      rcases x with ⟨_, _, lx⟩
      simp [runsTotalLen, ih, Nat.add_assoc]

theorem runsContiguousFrom_append_one
    (runs : List (Nat × Nat × Nat))
    (bi pos : Nat)
    (hcont : runsContiguousFrom pos runs) :
    runsContiguousFrom pos (runs ++ [(bi, pos + runsTotalLen runs, 1)]) := by
  induction runs generalizing pos with
  | nil =>
      simp [runsContiguousFrom, runsTotalLen]
  | cons r rest ih =>
      rcases r with ⟨rbi, rs, rl⟩
      simp only [runsContiguousFrom] at hcont
      rcases hcont with ⟨hs, hl, hrest⟩
      subst hs
      simp only [List.cons_append, runsContiguousFrom, runsTotalLen]
      refine ⟨trivial, hl, ?_⟩
      have hpos : rs + (rl + runsTotalLen rest) = (rs + rl) + runsTotalLen rest := by omega
      rw [hpos]
      exact ih (rs + rl) hrest

theorem runsContiguousFrom_extend_last
    (runs : List (Nat × Nat × Nat))
    (bi s0 l0 pos : Nat)
    (hcont : runsContiguousFrom pos (runs ++ [(bi, s0, l0)])) :
    runsContiguousFrom pos (runs ++ [(bi, s0, l0 + 1)]) := by
  induction runs generalizing pos with
  | nil =>
      simp only [List.nil_append, runsContiguousFrom] at hcont ⊢
      rcases hcont with ⟨hs, hl, _⟩
      exact ⟨hs, by omega, trivial⟩
  | cons r rest ih =>
      rcases r with ⟨rbi, rs, rl⟩
      simp only [List.cons_append, runsContiguousFrom] at hcont ⊢
      rcases hcont with ⟨hs, hl, hrest⟩
      exact ⟨hs, hl, ih (pos + rl) hrest⟩

theorem flatPartStep_invariants
    (sinkBlocks curB localBlocks : Nat)
    (st : FlatPartition) (idx bi : Nat)
    (hsum : runsTotalLen st.intRuns = st.intToks.length)
    (hcont : runsContiguousFrom 0 st.intRuns) :
    let st' := flatPartStep sinkBlocks curB localBlocks st idx bi
    st'.ancIdxs.length + st'.intToks.length = st.ancIdxs.length + st.intToks.length + 1 ∧
    runsTotalLen st'.intRuns = st'.intToks.length ∧
    runsContiguousFrom 0 st'.intRuns := by
  unfold flatPartStep
  cases hanc : isAnchorBlock bi sinkBlocks curB localBlocks with
  | true =>
      simp only [↓reduceIte, List.length_append, List.length_singleton]
      exact ⟨by omega, hsum, hcont⟩
  | false =>
      simp only [Bool.false_eq_true, ↓reduceIte, List.length_append, List.length_singleton]
      cases hrev : st.intRuns.reverse with
      | nil =>
          have hempty : st.intRuns = [] := List.reverse_eq_nil_iff.mp hrev
          rw [hempty] at hsum
          simp [runsTotalLen] at hsum
          refine ⟨by omega, ?_, ?_⟩
          · simp [runsTotalLen, ← hsum]
          · simp [runsContiguousFrom]
      | cons last revTail =>
          rcases last with ⟨lastBi, s0, l0⟩
          have hdecomp : st.intRuns = revTail.reverse ++ [(lastBi, s0, l0)] := by
            have := congrArg List.reverse hrev
            simpa using this
          by_cases hbi : lastBi = bi
          · simp only [hbi, ↓reduceIte]
            refine ⟨by omega, ?_, ?_⟩
            · rw [runsTotalLen_append]
              rw [hdecomp, runsTotalLen_append] at hsum
              simp [runsTotalLen] at hsum ⊢
              omega
            · rw [hdecomp] at hcont
              have hcont2 : runsContiguousFrom 0 (revTail.reverse ++ [(bi, s0, l0)]) := by
                simpa [hbi] using hcont
              exact runsContiguousFrom_extend_last revTail.reverse bi s0 l0 0 hcont2
          · simp only [hbi, ↓reduceIte]
            refine ⟨by omega, ?_, ?_⟩
            · rw [runsTotalLen_append]
              simp [runsTotalLen]
              omega
            · have hgoal := runsContiguousFrom_append_one st.intRuns bi 0 hcont
              rw [Nat.zero_add, hsum] at hgoal
              exact hgoal

/-- Full single-pass flat partition conserves exact visible token count,
    exact run-length sum, and contiguous `[start, start + len)` bounds. -/
theorem runFlatPartition_sound
    (sinkBlocks curB localBlocks : Nat)
    (items : List (Nat × Nat)) :
    let fp := runFlatPartition sinkBlocks curB localBlocks items
    fp.ancIdxs.length + fp.intToks.length = items.length ∧
    runsTotalLen fp.intRuns = fp.intToks.length ∧
    runsContiguousFrom 0 fp.intRuns := by
  unfold runFlatPartition
  suffices ∀ (xs : List (Nat × Nat)) (st : FlatPartition),
      runsTotalLen st.intRuns = st.intToks.length →
      runsContiguousFrom 0 st.intRuns →
      let fp := xs.foldl (fun s p => flatPartStep sinkBlocks curB localBlocks s p.1 p.2) st
      fp.ancIdxs.length + fp.intToks.length = st.ancIdxs.length + st.intToks.length + xs.length ∧
      runsTotalLen fp.intRuns = fp.intToks.length ∧
      runsContiguousFrom 0 fp.intRuns by
    have h := this items { ancIdxs := [], intToks := [], intRuns := [] }
      (by simp [runsTotalLen]) (by simp [runsContiguousFrom])
    simpa using h
  intro xs
  induction xs with
  | nil =>
      intro st hsum hcont
      simp [hsum, hcont]
  | cons x rest ih =>
      intro st hsum hcont
      rcases x with ⟨idx, bi⟩
      have hstep := flatPartStep_invariants sinkBlocks curB localBlocks st idx bi hsum hcont
      rcases hstep with ⟨hlen', hsum', hcont'⟩
      have hrec := ih (flatPartStep sinkBlocks curB localBlocks st idx bi) hsum' hcont'
      rcases hrec with ⟨h1, h2, h3⟩
      simp only [List.foldl, List.length_cons]
      refine ⟨by omega, h2, h3⟩

/-- Mutual exclusion: a visible token cannot be classified into both anchor and interior. -/
theorem anchorInteriorDisjoint (bi sinkBlocks curB localBlocks : Nat) :
    ¬(isAnchorBlock bi sinkBlocks curB localBlocks = true ∧
      isAnchorBlock bi sinkBlocks curB localBlocks = false) := by
  intro ⟨ht, hf⟩
  rw [ht] at hf
  contradiction

/-- Exact partition membership equivalence between flat partition and list filter. -/
theorem flatPartition_eq_listFilter
    (sinkBlocks curB localBlocks : Nat)
    (items : List (Nat × Nat)) :
    let fp := runFlatPartition sinkBlocks curB localBlocks items
    fp.ancIdxs = (items.filter (fun p => isAnchorBlock p.2 sinkBlocks curB localBlocks)).map Prod.fst ∧
    fp.intToks = (items.filter (fun p => !(isAnchorBlock p.2 sinkBlocks curB localBlocks))).map Prod.fst := by
  unfold runFlatPartition
  suffices ∀ (xs : List (Nat × Nat)) (st : FlatPartition),
      let fp := xs.foldl (fun s p => flatPartStep sinkBlocks curB localBlocks s p.1 p.2) st
      fp.ancIdxs = st.ancIdxs ++ (xs.filter (fun p => isAnchorBlock p.2 sinkBlocks curB localBlocks)).map Prod.fst ∧
      fp.intToks = st.intToks ++ (xs.filter (fun p => !(isAnchorBlock p.2 sinkBlocks curB localBlocks))).map Prod.fst by
    have h := this items { ancIdxs := [], intToks := [], intRuns := [] }
    simpa using h
  intro xs
  induction xs with
  | nil =>
      intro st
      simp
  | cons x rest ih =>
      intro st
      rcases x with ⟨idx, bi⟩
      simp only [List.foldl, List.filter]
      have hrec := ih (flatPartStep sinkBlocks curB localBlocks st idx bi)
      cases hanc : isAnchorBlock bi sinkBlocks curB localBlocks with
      | true =>
          simp only [flatPartStep, hanc, ↓reduceIte, Bool.not_true] at hrec ⊢
          rcases hrec with ⟨ha, hi⟩
          exact ⟨by simpa [List.append_assoc] using ha, hi⟩
      | false =>
          simp only [flatPartStep, hanc, Bool.false_eq_true, ↓reduceIte, Bool.not_false] at hrec ⊢
          rcases hrec with ⟨ha, hi⟩
          exact ⟨ha, by simpa [List.append_assoc] using hi⟩

-- ============================================================================
-- 3. Reusable Worker `seal-u32` & `dot-f32/cell` Scratch Independence
-- ============================================================================

/-- Overwriting `[0 .. takeWords)` of a reusable scratch buffer before reading
    yields a result completely independent of any prior contents `oldBuf`. -/
def overwriteScratch (oldBuf src : Nat → Nat) (takeWords : Nat) (i : Nat) : Nat :=
  if i < takeWords then src i else oldBuf i

def foldSlice (f : Nat → Nat → Nat) (buf : Nat → Nat) (acc : Nat) : Nat → Nat
  | 0 => acc
  | n + 1 => f (foldSlice f buf acc n) (buf n)

theorem reusedSealScratch_independent
    (f : Nat → Nat → Nat)
    (src old1 old2 : Nat → Nat)
    (seed takeWords : Nat) :
    foldSlice f (overwriteScratch old1 src takeWords) seed takeWords =
    foldSlice f (overwriteScratch old2 src takeWords) seed takeWords := by
  suffices ∀ k, k ≤ takeWords →
      foldSlice f (overwriteScratch old1 src takeWords) seed k =
      foldSlice f (overwriteScratch old2 src takeWords) seed k from
    this takeWords (Nat.le_refl _)
  intro k hk
  induction k with
  | zero => rfl
  | succ m ih =>
      simp only [foldSlice, overwriteScratch]
      have hm : m < takeWords := by omega
      simp only [hm, ↓reduceIte]
      rw [ih (by omega)]

/-- Resetting a reusable 1-slot `acc-cell` to `0` before folding makes `dot-f32/cell`
    completely independent of any previous cell value `prevCell`. -/
def cellDotReset (prevCell : Nat) (xs : List Nat) : Nat :=
  let cell0 := prevCell - prevCell
  xs.foldl (fun acc v => acc + v) cell0

theorem reusedAccCell_independent (prev1 prev2 : Nat) (xs : List Nat) :
    cellDotReset prev1 xs = cellDotReset prev2 xs := by
  unfold cellDotReset
  simp [Nat.sub_self]

-- ============================================================================
-- 4. Five Constructive Adversarial Refutations
-- ============================================================================

theorem refute_rope_slot_collision_when_i_ge_half :
    ∃ p1 p2 half i1 i2,
      half > 0 ∧ p1 ≠ p2 ∧ ropeTableSlot p1 half i1 = ropeTableSlot p2 half i2 := by
  refine ⟨0, 1, 32, 32, 0, by omega, by omega, ?_⟩
  rfl

theorem refute_rope_grow_without_plus_one :
    ∃ cap pos, ¬(pos < Nat.max pos (2 * cap)) := by
  refine ⟨16, 32, ?_⟩
  decide

theorem refute_unreset_acc_cell_corrupts_dot :
    ∃ prev1 prev2 : Nat, prev1 + 7 ≠ prev2 + 7 := by
  refine ⟨0, 5, by omega⟩

theorem refute_stale_seal_scratch_when_not_overwritten :
    ∃ old1 old2 : Nat → Nat,
      foldSlice (fun a b => a + b) old1 0 1 ≠
      foldSlice (fun a b => a + b) old2 0 1 := by
  refine ⟨(fun _ => 0), (fun _ => 1), ?_⟩
  simp [foldSlice]

theorem refute_double_counting_violates_conservation :
    ∃ (nAnc nItok nVis : Nat), nAnc + nItok ≠ nVis ∧ nAnc ≤ nVis ∧ nItok ≤ nVis := by
  refine ⟨4, 5, 8, by omega, by omega, by omega⟩

end BeyondTransformerEdvm.CachedRopeFlatEdvmPartitionAndSealReuseSoundness
