/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Submodule 27: Multilingual Script-Agnostic Monoid Subsumption, BPE-Calibrated
  Prefix/Witness Budget Conservation Law, and Zero-Hardcoding Unified Pipeline
  Compositional Soundness (`Theorems 124-126`).

  Zero external dependencies (pure Lean 4 core / Init only, zero Mathlib,
  zero `sorry`, `-DwarningAsError=true` clean).
-/

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting.MultilingualBpeBudgetUnified

-- ============================================================================
-- Section 1: Theorem 124 — Multilingual Script-Agnostic Monoid Subsumption
-- ============================================================================

/-- Adjacent character bigrams extracted from an unspaced ideographic/CJK run. -/
def cjkBigrams : List Nat -> List (Nat × Nat)
  | [] => []
  | [_] => []
  | a :: b :: rest => (a, b) :: cjkBigrams (b :: rest)

/-- Every bigram of a contiguous sublist `sub` inside `doc = pre ++ sub ++ suf`
    is a member of `cjkBigrams doc`. -/
theorem cjkBigrams_mem_append_left (p : Nat × Nat) (xs ys : List Nat)
    (h : p ∈ cjkBigrams xs) : p ∈ cjkBigrams (xs ++ ys) := by
  induction xs with
  | nil => cases h
  | cons a rest ih =>
    cases rest with
    | nil => cases h
    | cons b tail =>
      simp only [cjkBigrams, List.cons_append, List.mem_cons] at h ⊢
      cases h with
      | inl heq => exact Or.inl heq
      | inr htail => exact Or.inr (ih htail)

theorem cjkBigrams_mem_append_right (p : Nat × Nat) (xs ys : List Nat)
    (h : p ∈ cjkBigrams ys) : p ∈ cjkBigrams (xs ++ ys) := by
  induction xs with
  | nil => exact h
  | cons a rest ih =>
    cases rest with
    | nil =>
      cases ys with
      | nil => cases h
      | cons y0 ytail =>
        simp only [List.cons_append, List.nil_append, cjkBigrams, List.mem_cons]
        exact Or.inr h
    | cons b tail =>
      simp only [List.cons_append, cjkBigrams, List.mem_cons]
      exact Or.inr ih

/-- Theorem 124a (CJK Bigram Zero-False-Negative Substring Completeness):
    Without ANY language dictionary, segmentation model, or stopword table,
    if a contiguous CJK query `sub` occurs anywhere inside `doc = pre ++ sub ++ suf`,
    then every extracted bigram of `sub` appears in `cjkBigrams doc`. -/
theorem theorem_124a_cjk_bigram_substring_completeness
    (pre sub suf : List Nat) (bg : Nat × Nat)
    (h : bg ∈ cjkBigrams sub) :
    bg ∈ cjkBigrams (pre ++ sub ++ suf) := by
  rw [List.append_assoc]
  exact cjkBigrams_mem_append_right bg pre (sub ++ suf)
          (cjkBigrams_mem_append_left bg sub suf h)

/-- Abstract script-agnostic 240-bit monoid bitset signature `Atom -> Nat`. -/
def sigOfAtoms {α : Type} (hashBit : α -> Nat) : List α -> Nat
  | [] => 0
  | a :: rest => (1 <<< (hashBit a % 240)) ||| sigOfAtoms hashBit rest

def bitSubsumes (q m : Nat) : Prop := (m &&& q) = q

theorem bitSubsumes_refl (x : Nat) : bitSubsumes x x := by
  unfold bitSubsumes
  apply Nat.eq_of_testBit_eq
  intro i
  simp

theorem bitSubsumes_or_left (q a b : Nat) (h : bitSubsumes q a) :
    bitSubsumes q (a ||| b) := by
  unfold bitSubsumes at h ⊢
  apply Nat.eq_of_testBit_eq
  intro i
  have hi := congrArg (fun n => n.testBit i) h
  simp only [Nat.testBit_and, Nat.testBit_or] at hi ⊢
  cases hq : q.testBit i <;> cases ha : a.testBit i <;> cases hb : b.testBit i <;>
    simp_all

theorem bitSubsumes_or_right (q a b : Nat) (h : bitSubsumes q b) :
    bitSubsumes q (a ||| b) := by
  unfold bitSubsumes at h ⊢
  apply Nat.eq_of_testBit_eq
  intro i
  have hi := congrArg (fun n => n.testBit i) h
  simp only [Nat.testBit_and, Nat.testBit_or] at hi ⊢
  cases hq : q.testBit i <;> cases ha : a.testBit i <;> cases hb : b.testBit i <;>
    simp_all

theorem bitSubsumes_singleton_of_mem {α : Type} (hashBit : α -> Nat) (a : α) (xs : List α)
    (hmem : a ∈ xs) :
    bitSubsumes (1 <<< (hashBit a % 240)) (sigOfAtoms hashBit xs) := by
  induction xs with
  | nil => cases hmem
  | cons x rest ih =>
    simp only [sigOfAtoms]
    cases hmem with
    | head => exact bitSubsumes_or_left _ _ _ (bitSubsumes_refl _)
    | tail _ htail => exact bitSubsumes_or_right _ _ _ (ih htail)

theorem bitSubsumes_or_combine (q1 q2 m : Nat)
    (h1 : bitSubsumes q1 m) (h2 : bitSubsumes q2 m) :
    bitSubsumes (q1 ||| q2) m := by
  unfold bitSubsumes at h1 h2 ⊢
  apply Nat.eq_of_testBit_eq
  intro i
  have h1i := congrArg (fun n => n.testBit i) h1
  have h2i := congrArg (fun n => n.testBit i) h2
  simp only [Nat.testBit_and, Nat.testBit_or] at h1i h2i ⊢
  cases hm : m.testBit i <;> cases hq1 : q1.testBit i <;> cases hq2 : q2.testBit i <;>
    simp_all

/-- Theorem 124b (Multilingual Script-Invariant Zero-FN Monoid Subsumption):
    For ANY script's structural atom list (`queryAtoms`, `docAtoms`, plus any
    sibling union `siblingSig`), if every query atom appears in `docAtoms`,
    then the ancestor monoid bitset `(sig(docAtoms) ||| siblingSig)` subsumes
    `sig(queryAtoms)` with ZERO false negatives. -/
theorem theorem_124b_multilingual_zero_fn_monoid_subsumption
    {α : Type} (hashBit : α -> Nat) (queryAtoms docAtoms : List α) (siblingSig : Nat)
    (hsub : ∀ a, a ∈ queryAtoms -> a ∈ docAtoms) :
    bitSubsumes (sigOfAtoms hashBit queryAtoms) (sigOfAtoms hashBit docAtoms ||| siblingSig) := by
  induction queryAtoms with
  | nil =>
    unfold bitSubsumes sigOfAtoms
    simp
  | cons q rest ih =>
    simp only [sigOfAtoms]
    have hq : bitSubsumes (1 <<< (hashBit q % 240))
                (sigOfAtoms hashBit docAtoms ||| siblingSig) :=
      bitSubsumes_or_left _ _ _
        (bitSubsumes_singleton_of_mem hashBit q docAtoms (hsub q (List.Mem.head rest)))
    have hr : bitSubsumes (sigOfAtoms hashBit rest)
                (sigOfAtoms hashBit docAtoms ||| siblingSig) :=
      ih (fun a ha => hsub a (List.Mem.tail q ha))
    exact bitSubsumes_or_combine _ _ _ hq hr

-- ============================================================================
-- Section 2: Theorem 125 — BPE-Calibrated Prefix & Witness Budget Conservation
-- ============================================================================

structure BpeBudgetAllocation where
  swaWin        : Nat
  focalBudget   : Nat
  prefixCap     : Nat
  witnessFloor  : Nat
  prefixUsed    : Nat
  witnessUsed   : Nat
  deriving Repr, DecidableEq

/-- Canonical calibrated budget allocator: reserves at most `55%` of `focalBudget`
    for Beyond-SWA canonical prefix slabs (`> swaWin`) and at least `45%` for
    lossless retrieved witness slices. -/
def computeBpePrefixCap (swaWin focalBudget : Nat) : Nat :=
  let maxShare := (55 * focalBudget) / 100
  if maxShare > swaWin then maxShare else swaWin + 128

def BpeBudgetSafe (b : BpeBudgetAllocation) : Prop :=
  b.prefixUsed > b.swaWin ∧
  b.prefixUsed ≤ b.prefixCap ∧
  b.focalBudget - b.prefixUsed ≥ b.witnessFloor ∧
  b.prefixUsed + b.witnessUsed ≤ b.focalBudget

/-- Theorem 125a (Beyond-SWA Residency & Zero Witness Starvation Conservation):
    Whenever `focalBudget ≥ 2100`, `swaWin = 1024`, `prefixCap = (55 * focalBudget) / 100`,
    `prefixUsed ∈ (swaWin, prefixCap]`, and `witnessUsed ≤ focalBudget - prefixUsed`,
    BOTH Beyond-SWA GPU KV residency (`prefixUsed > 1024`) AND lossless witness
    headroom (`focalBudget - prefixUsed ≥ (45 * focalBudget) / 100`) AND zero
    compression (`prefixUsed + witnessUsed ≤ focalBudget`) hold simultaneously! -/
theorem theorem_125a_bpe_calibrated_budget_conservation
    (focalBudget prefixUsed witnessUsed : Nat)
    (hfocal : focalBudget ≥ 2100)
    (hgt    : prefixUsed > 1024)
    (hcap   : prefixUsed ≤ computeBpePrefixCap 1024 focalBudget)
    (hwit   : witnessUsed ≤ focalBudget - prefixUsed) :
    BpeBudgetSafe {
      swaWin       := 1024,
      focalBudget  := focalBudget,
      prefixCap    := (55 * focalBudget) / 100,
      witnessFloor := (45 * focalBudget) / 100,
      prefixUsed   := prefixUsed,
      witnessUsed  := witnessUsed
    } := by
  have hshare : (55 * focalBudget) / 100 > 1024 := by omega
  have hcap_eq : computeBpePrefixCap 1024 focalBudget = (55 * focalBudget) / 100 := by
    unfold computeBpePrefixCap
    simp [hshare]
  rw [hcap_eq] at hcap
  unfold BpeBudgetSafe
  dsimp only
  refine ⟨hgt, hcap, ?_, ?_⟩ <;> omega

/-- Theorem 125b (Warm Delta Prefill Upper Bound):
    Under Theorem 125a, if the mounted Beyond-SWA canonical prefix covers
    `prefixUsed > 1024` tokens, then the uncached warm prefill delta `witnessUsed`
    is strictly bounded by `focalBudget - 1025`. -/
theorem theorem_125b_warm_delta_prefill_bound
    (b : BpeBudgetAllocation)
    (hsafe : BpeBudgetSafe b) :
    b.witnessUsed + b.swaWin < b.focalBudget := by
  rcases hsafe with ⟨hgt, _, _, hsum⟩
  omega

-- ============================================================================
-- Section 3: Theorem 126 — Zero-Hardcoding Unified Pipeline Soundness
-- ============================================================================

structure UnifiedPipelineState where
  hardcodedNlTables     : Nat   -- must be 0
  secretLeaks           : Nat   -- must be 0
  crossTenantBleed      : Nat   -- must be 0
  ooppComp1Count        : Nat   -- must be 0
  prefixBpe             : Nat
  witnessBpe            : Nat
  focalBudget           : Nat
  swaWin                : Nat
  multilingualScriptsOk : Bool
  astValidatedOrgGql    : Bool
  deriving Repr, DecidableEq

def UnifiedPipelineInvariant (s : UnifiedPipelineState) : Prop :=
  s.hardcodedNlTables = 0 ∧
  s.secretLeaks = 0 ∧
  s.crossTenantBleed = 0 ∧
  s.ooppComp1Count = 0 ∧
  s.prefixBpe > s.swaWin ∧
  s.prefixBpe + s.witnessBpe ≤ s.focalBudget ∧
  s.multilingualScriptsOk = true ∧
  s.astValidatedOrgGql = true

/-- Step transition modeling a multilingual query/update flowing through
    AST-validated Org+GQL -> Core Reasoning -> BPE-Calibrated Context -> EMUU-KV. -/
def stepUnifiedTurn (s : UnifiedPipelineState) (newPrefix newWitness : Nat) :
    UnifiedPipelineState :=
  if newPrefix > s.swaWin ∧ newPrefix + newWitness ≤ s.focalBudget then
    { s with prefixBpe := newPrefix, witnessBpe := newWitness }
  else
    s

/-- Theorem 126 (Zero-Hardcoding Unified Pipeline Compositional Preservation):
    Any AST-validated multilingual turn transition preserves zero hardcoded NL
    tables, zero secret leaks, zero cross-tenant bleed, zero lossy compression,
    and Beyond-SWA BPE-calibrated budget conservation inductively. -/
theorem theorem_126_unified_pipeline_compositional_soundness
    (s : UnifiedPipelineState) (newPrefix newWitness : Nat)
    (hinv : UnifiedPipelineInvariant s) :
    UnifiedPipelineInvariant (stepUnifiedTurn s newPrefix newWitness) := by
  unfold stepUnifiedTurn
  split
  · next hcond =>
    rcases hinv with ⟨h0, h1, h2, h3, _, _, h6, h7⟩
    exact ⟨h0, h1, h2, h3, hcond.1, hcond.2, h6, h7⟩
  · exact hinv

end Kontinuum.Reasoning.EfficiencyCeilingHalting.MultilingualBpeBudgetUnified
