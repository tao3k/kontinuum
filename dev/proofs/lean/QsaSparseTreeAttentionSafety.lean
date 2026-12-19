/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Challenge C3 (ADR-0073 Hard Risk #2 Adversarial Red-Team):
  QSA 1M Sparse Attention (`indexer_compress_ratio = 4`, `budget = 2048`)
  Set-Disjointness / Softmax Double-Weighting Refutation, Partial Tail Block
  Causality, and SpecFrontier Tree-Ancestor Block Isolation
  (`QsaSparseTreeAttentionSafety.lean`).

  Zero-import standalone Lean 4 suite (auto-discovered by FunFlow DAG,
  verified with `-DwarningAsError=true`, zero `sorry`, zero custom axioms).

  Audited baselines & gaps challenged:
    - `Qwen4EscapeVelocitySafety.lean` (Thm 6) and `QuantizedMlaMoeDsa.lean` (Thm 98)
      only bound integer block counts (`(sSink + sLocal + sTopK) * 4 <= 2048`), omitting:
        (1) overlap between Sink, Local, and Top-K sets (silent softmax double-weighting),
        (2) partial 4-token tail blocks when `(pos + 1) % 4 != 0` (future-token leak),
        (3) cross-branch sibling compressed-key aliasing in `SpecFrontier` trees.
-/

namespace Kontinuum.Challenge.C3QsaSparseTree

def kQsaBlockSize : Nat := 4
def kQsaBudgetToks : Nat := 2048
def kQsaMaxBlocks : Nat := 512   -- 2048 / 4
def kQsaMaxCtx : Nat := 1048576

/-! ### 1. Exact Deduplicated Block Union vs. Naive Concatenation -/

def insertUniq (b : Nat) (bs : List Nat) : List Nat :=
  if bs.contains b then bs else b :: bs

def dedupBlocks : List Nat → List Nat
  | [] => []
  | b :: bs => insertUniq b (dedupBlocks bs)

def naiveQsaSelect (sink localW topK : List Nat) : List Nat :=
  sink ++ localW ++ topK

def dedupQsaSelect (sink localW topK : List Nat) : List Nat :=
  dedupBlocks (sink ++ localW ++ topK)

/-- Positive unnormalized softmax-mass sum over selected block IDs (`mass b >= 1`). -/
def attentionMassSum (mass : Nat → Nat) (selected : List Nat) : Nat :=
  selected.foldl (fun acc b => acc + mass b) 0

private theorem mem_insertUniq {x y : Nat} {xs : List Nat} :
    y ∈ insertUniq x xs ↔ y = x ∨ y ∈ xs := by
  unfold insertUniq
  split
  · rename_i h
    have hx := List.contains_iff_mem.mp h
    exact ⟨Or.inr, fun hy => hy.elim (fun heq => heq ▸ hx) id⟩
  · simp [List.mem_cons]

private theorem nodup_insertUniq {x : Nat} {xs : List Nat} (hnd : xs.Nodup) :
    (insertUniq x xs).Nodup := by
  unfold insertUniq
  split
  · exact hnd
  · rename_i h
    have hnx : x ∉ xs := fun hm => h (List.contains_iff_mem.mpr hm)
    simpa [List.nodup_cons] using ⟨hnx, hnd⟩

theorem mem_dedupBlocks {x : Nat} {xs : List Nat} : x ∈ dedupBlocks xs ↔ x ∈ xs := by
  induction xs with
  | nil => simp [dedupBlocks]
  | cons a rest ih => simp [dedupBlocks, mem_insertUniq, ih]

theorem nodup_dedupBlocks (xs : List Nat) : (dedupBlocks xs).Nodup := by
  induction xs with
  | nil => simp [dedupBlocks]
  | cons a rest ih => exact nodup_insertUniq ih

theorem length_dedupBlocks_le (xs : List Nat) : (dedupBlocks xs).length ≤ xs.length := by
  induction xs with
  | nil => simp [dedupBlocks]
  | cons a rest ih =>
    unfold dedupBlocks insertUniq
    split <;> simp <;> omega

/-- Theorem 1 (Refutation #1 — Silent Softmax Double-Weighting on Overlapping Sets):
    When `sink`, `localW`, and `topK` overlap (e.g. short context `pos < 144`, OR Top-K
    selecting attention-sink block `0` or a local-window block), naive concatenation
    attends duplicated blocks twice and strictly inflates the softmax partition sum! -/
theorem refute_naive_qsa_double_weighting :
    let sink := [0, 1, 2, 3]
    let localW := [2, 3, 4, 5]     -- overlaps sink on {2, 3} at short context!
    let topK := [0, 5]             -- overlaps both sink (0) and localW (5)!
    let mass : Nat → Nat := fun _ => 10
    ¬ (naiveQsaSelect sink localW topK).Nodup ∧
    (dedupQsaSelect sink localW topK).Nodup ∧
    attentionMassSum mass (naiveQsaSelect sink localW topK) = 100 ∧
    attentionMassSum mass (dedupQsaSelect sink localW topK) = 60 ∧
    attentionMassSum mass (dedupQsaSelect sink localW topK) <
      attentionMassSum mass (naiveQsaSelect sink localW topK) := by
  decide

/-- Theorem 2 (Exact Set-Union, No-Duplicate & 1M Budget Preservation):
    `dedupQsaSelect` eliminates every duplicate while retaining the exact union of Sink,
    Local, and Top-K blocks, preserving the `<= 2048` token budget (and `512x` cut at 1M). -/
theorem dedup_qsa_nodup_exact_set_and_budget
    (sink localW topK : List Nat)
    (hCap : sink.length + localW.length + topK.length ≤ kQsaMaxBlocks) :
    (dedupQsaSelect sink localW topK).Nodup ∧
    (∀ b, b ∈ dedupQsaSelect sink localW topK ↔ b ∈ sink ∨ b ∈ localW ∨ b ∈ topK) ∧
    (dedupQsaSelect sink localW topK).length * kQsaBlockSize ≤ kQsaBudgetToks ∧
    kQsaMaxCtx / kQsaBudgetToks = 512 := by
  refine ⟨nodup_dedupBlocks _, ?_, ?_, by decide⟩
  · intro b
    simp only [dedupQsaSelect, mem_dedupBlocks, List.mem_append, or_assoc]
  · have hle := length_dedupBlocks_le (sink ++ localW ++ topK)
    simp only [List.length_append] at hle
    unfold dedupQsaSelect kQsaMaxBlocks kQsaBlockSize kQsaBudgetToks at *
    omega

/-! ### 2. Partial 4-Token Tail Block Causality & Residual Uncompressed Tokens -/

def blockStart (b : Nat) : Nat := b * kQsaBlockSize
def blockEnd (b : Nat) : Nat := b * kQsaBlockSize + (kQsaBlockSize - 1)
def fullCausalBlockCount (pos : Nat) : Nat := (pos + 1) / kQsaBlockSize
def tailUncompressedCount (pos : Nat) : Nat := (pos + 1) % kQsaBlockSize

/-- A compressed 4-token block `b` is strictly causal for query position `pos` iff
    ALL 4 member token positions `[4*b .. 4*b+3]` satisfy `t <= pos`. -/
def blockFullyCausal (b pos : Nat) : Prop :=
  ∀ off < kQsaBlockSize, blockStart b + off ≤ pos

/-- Theorem 3 (Exact Full-Block Causality Criterion + Partial Tail Leak Refutation):
      1. `blockFullyCausal b pos ↔ b < fullCausalBlockCount pos` (`4*b + 3 <= pos`).
      2. Partition completeness: every token `t <= pos` lies EITHER in a unique full
         compressed block `b < fullCausalBlockCount pos` OR in the uncompressed tail
         `[4 * fullCausalBlockCount pos .. pos]` (at most `3` tokens!).
      3. Refutation: at `pos = 5`, compressed block `1` (`[4, 5, 6, 7]`) starts at `4 <= 5`
         yet contains future tokens `6, 7 > 5` (`¬ blockFullyCausal 1 5`).
      4. Budget reservation: pinning `<= 511` full compressed blocks (`<= 2044` tokens)
         plus the `<= 3` uncompressed tail tokens strictly satisfies `<= 2047 < 2048`! -/
theorem qsa_partial_tail_causality_and_refutation :
    (∀ b pos, blockFullyCausal b pos ↔ b < fullCausalBlockCount pos) ∧
    (∀ pos, fullCausalBlockCount pos * kQsaBlockSize + tailUncompressedCount pos = pos + 1) ∧
    (∀ pos, tailUncompressedCount pos ≤ 3) ∧
    (blockStart 1 ≤ 5 ∧ ¬ blockFullyCausal 1 5) ∧
    (∀ fullSel pos, fullSel ≤ kQsaMaxBlocks - 1 →
      fullSel * kQsaBlockSize + tailUncompressedCount pos ≤ kQsaBudgetToks) := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · intro b pos
    unfold blockFullyCausal blockStart fullCausalBlockCount kQsaBlockSize
    constructor
    · intro hall
      have h3 := hall 3 (by omega)
      omega
    · intro hlt off hoff
      omega
  · intro pos
    unfold fullCausalBlockCount tailUncompressedCount kQsaBlockSize
    omega
  · intro pos
    unfold tailUncompressedCount kQsaBlockSize
    omega
  · refine ⟨by decide, ?_⟩
    intro h
    have h2 := h 2 (by decide)
    unfold blockStart kQsaBlockSize at h2
    omega
  · intro fullSel pos hSel
    unfold tailUncompressedCount kQsaMaxBlocks kQsaBlockSize kQsaBudgetToks at *
    omega

/-! ### 3. SpecFrontier Tree-Ancestor Block Isolation (Preventing Sibling Key Aliasing) -/

/-- Well-formed topological `SpecFrontier` forest: `parent i < i` for every non-root node.
    `none` marks root nodes attached to the committed linear prefix `[0 .. rootPos - 1]`. -/
structure SpecTree where
  size   : Nat
  parent : Nat → Option Nat
  topo   : ∀ i p, parent i = some p → p < i

/-- Fuel-indexed ancestor check (`isAnc t fuel a q` = node `a` lies on path from `q` to root). -/
def isAnc (t : SpecTree) : Nat → Nat → Nat → Bool
  | 0, a, q => decide (a = q)
  | fuel + 1, a, q =>
    if a = q then true
    else match t.parent q with
      | none => false
      | some p => isAnc t fuel a p

/-- Exact ancestor relation using `q` itself as tight fuel (valid because `parent q < q`!). -/
def ancestorOf (t : SpecTree) (a q : Nat) : Bool :=
  isAnc t q a q

private theorem isAnc_le (t : SpecTree) :
    ∀ fuel a q, isAnc t fuel a q = true → a ≤ q
  | 0, a, q, h => by
    simp only [isAnc, decide_eq_true_eq] at h; omega
  | fuel + 1, a, q, h => by
    simp only [isAnc] at h
    split at h
    · rename_i heq; omega
    · cases hp : t.parent q with
      | none => simp [hp] at h
      | some p =>
        simp only [hp] at h
        have hlt := t.topo q p hp
        have hle := isAnc_le t fuel a p h
        omega

private theorem isAnc_fuel_mono (t : SpecTree) :
    ∀ f1 f2 a q, f1 ≤ f2 → isAnc t f1 a q = true → isAnc t f2 a q = true
  | 0, f2, a, q, _, h => by
    simp only [isAnc, decide_eq_true_eq] at h
    subst h
    cases f2 <;> simp [isAnc]
  | f1 + 1, 0, _, _, hle, _ => by omega
  | f1 + 1, f2 + 1, a, q, hle, h => by
    simp only [isAnc] at h ⊢
    split at h
    · rename_i heq; simp [heq]
    · rename_i hne; simp only [hne, ↓reduceIte]
      cases hp : t.parent q with
      | none => simp [hp] at h
      | some p =>
        simp only [hp] at h ⊢
        exact isAnc_fuel_mono t f1 f2 a p (by omega) h

/-- A versioned QSA compressed block key:
    - `committed b`: belongs to the shared immutable prefix `[0 .. rootPos - 1]` (zero copy!)
    - `speculative b lastNode`: spans speculative tree tokens ending at tree node `lastNode`. -/
inductive QsaBlockKey where
  | committed   (blockId : Nat)
  | speculative (blockId : Nat) (lastNode : Nat)
  deriving DecidableEq

def QsaBlockKey.legalForNode (t : SpecTree) (rootPos : Nat) (nodePos : Nat → Nat)
    (qNode : Nat) : QsaBlockKey → Bool
  | committed b => decide (b < fullCausalBlockCount rootPos)
  | speculative b lastNode =>
    decide (blockEnd b ≤ nodePos qNode) && ancestorOf t lastNode qNode

/-- Concrete 4-node branching tree: `parent = [none, some 0, some 0, some 1]`
    (nodes `1` and `2` are SIBLINGS at identical logical position `5`!). -/
def forkTree4 : SpecTree where
  size := 4
  parent := fun i => match i with
    | 1 => some 0
    | 2 => some 0
    | 3 => some 1
    | _ => none
  topo := by
    intro i p hp
    match i with
    | 0 => simp at hp
    | 1 => simp at hp; omega
    | 2 => simp at hp; omega
    | 3 => simp at hp; omega
    | _ + 4 => simp at hp

/-- Theorem 4 (Refutation #2 — Cross-Branch Sibling Aliasing Under Position-Only Keying):
    In `forkTree4` with positions `[4, 5, 5, 6]`, siblings `1` and `2` map to the EXACT SAME
    logical `(blockId = 1, pos = 5)`. Under naive position-only indexing, node `3` (child of
    `1`) cannot distinguish branch `2`'s compressed block from branch `1`'s!
    Under versioned `QsaBlockKey.speculative b lastNode`, branch `2`'s block is STRICTLY
    REJECTED for node `3` (`ancestorOf forkTree4 2 3 = false`), while branch `1`'s block is
    ADMITTED (`ancestorOf forkTree4 1 3 = true`). -/
theorem refute_sibling_aliasing_and_verify_versioned_key :
    let pos : Nat → Nat := fun i => match i with | 0 => 4 | 1 => 5 | 2 => 5 | _ => 6
    -- Siblings 1 and 2 share identical position 5 and blockId 1:
    pos 1 = pos 2 ∧ pos 1 / kQsaBlockSize = pos 2 / kQsaBlockSize ∧
    -- Versioned keys keep them strictly distinct and block sibling leakage into node 3:
    QsaBlockKey.speculative 1 1 ≠ QsaBlockKey.speculative 1 2 ∧
    ancestorOf forkTree4 1 3 = true ∧
    ancestorOf forkTree4 2 3 = false ∧
    QsaBlockKey.legalForNode forkTree4 4 pos 3 (QsaBlockKey.speculative 1 2) = false ∧
    -- Committed prefix block 0 is shared with zero copy across BOTH sibling branches:
    QsaBlockKey.legalForNode forkTree4 4 pos 1 (QsaBlockKey.committed 0) = true ∧
    QsaBlockKey.legalForNode forkTree4 4 pos 2 (QsaBlockKey.committed 0) = true := by
  decide

/-- Theorem 5 (General SpecTree Ancestor Order & Zero-Leak Admissibility):
    For EVERY well-formed `SpecTree`:
      1. `ancestorOf` is reflexive (`a = q → ancestorOf t a q = true`).
      2. `ancestorOf` is antisymmetric/acyclic (`ancestorOf t a q ∧ ancestorOf t q a → a = q`).
      3. Every admitted `committed b` block is strictly fully causal for `rootPos` (and any
         descendant `nodePos q >= rootPos`).
      4. Every admitted `speculative b lastNode` block has `lastNode <= qNode`, lies on `qNode`'s
         unique ancestor chain, and has ALL 4 member tokens `<= nodePos qNode`. -/
theorem tree_ancestor_isolated_qsa_soundness (t : SpecTree) :
    (∀ q, ancestorOf t q q = true) ∧
    (∀ a q, ancestorOf t a q = true → ancestorOf t q a = true → a = q) ∧
    (∀ a p q, t.parent q = some p → ancestorOf t a p = true → ancestorOf t a q = true) ∧
    (∀ rootPos nodePos qNode k,
      rootPos ≤ nodePos qNode →
      QsaBlockKey.legalForNode t rootPos nodePos qNode k = true →
      match k with
      | QsaBlockKey.committed b => blockFullyCausal b (nodePos qNode)
      | QsaBlockKey.speculative b lastNode =>
          blockFullyCausal b (nodePos qNode) ∧ lastNode ≤ qNode ∧ ancestorOf t lastNode qNode = true) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro q; unfold ancestorOf; cases q <;> simp [isAnc]
  · intro a q haq hqa
    have h1 := isAnc_le t q a q haq
    have h2 := isAnc_le t a q a hqa
    omega
  · intro a p q hp hap
    have hlt := t.topo q p hp
    cases q with
    | zero => omega
    | succ q' =>
      unfold ancestorOf isAnc
      by_cases heq : a = q' + 1
      · simp [heq]
      · simp only [heq, ↓reduceIte, hp]
        exact isAnc_fuel_mono t p q' a p (by omega) hap
  · intro rootPos nodePos qNode k hge hleg
    cases k with
    | committed b =>
      simp only [QsaBlockKey.legalForNode, decide_eq_true_eq] at hleg
      intro off hoff
      unfold blockStart fullCausalBlockCount kQsaBlockSize at *
      omega
    | speculative b lastNode =>
      simp only [QsaBlockKey.legalForNode, Bool.and_eq_true, decide_eq_true_eq] at hleg
      refine ⟨?_, isAnc_le t qNode lastNode qNode hleg.2, hleg.2⟩
      intro off hoff
      unfold blockStart blockEnd kQsaBlockSize at *
      omega

end Kontinuum.Challenge.C3QsaSparseTree
