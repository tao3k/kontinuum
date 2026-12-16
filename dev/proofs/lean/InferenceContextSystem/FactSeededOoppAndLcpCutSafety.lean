/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Constitutional Law 34 — Prefix-Monotonic C4 Causal-Cut LCP Delta Mounting,
Model-Native Grounded Empty-Thought Closure & Defeat-Fenced ORG/GQL Fact-Skeleton
Copula-Bridge OOPP Speculative Verification (`FactSeededOoppAndLcpCutSafety.lean`).

Proves (`0 sorry`, `0 axiom`, `-DwarningAsError=true`):
  - `FG-1a`: Prefix-Monotonic C4 Causal-Cut LCP Delta Mount Soundness, Epoch/Digest
    Fence & GDN Prefix Slot Reclamation (`computeLcpLen`, zero redundant ancestor
    re-prefill, zero stale/defeated/mutated prefix reuse).
  - `FG-1b`: Model-Native Grounded Empty-Thought Closure Admissibility, Idempotency
    & Zero-False-Positive Plain-Prompt Guard (`emptyThoughtClosureDelta`).
  - `FG-1c`: Defeat-Fenced & Tenant-Fenced Focal Fact-Skeleton Extraction +
    Single-Pass Grounded Corpus Indexing (`factNodeAdmissible`, zero double-indexing).
  - `FG-1d`: Fact-Skeleton Multi-Branch Tree Topological Validity (`parent[0] = -1`,
    `0 <= parent[i] < i`, `|V| <= hwCap`, zero duplicate siblings) & Unconditional
    `0-ULP` Target-Model GPU Verification (`verifyFactWaveExact`).
  - `FG-1e`: Maxwell's Demon Fact-Skeleton Online ROI Circuit-Breaker (`missStreak >= 2`
    -> zero speculative waste on cold non-extractive prose; verified hit resets streak).
  - `[RED-NEG-FG-1..8]`: Eight constructive refutations matching the 8 kernel-checked
    `LeanPoo.Quint` delta mutants in `IcsFactSeededOoppAndLcpCutSpec.lean`.
-/

namespace Kontinuum.InferenceContextSystem.FactSeededOoppAndLcpCutSafety

/-! ## 1. `FG-1a`: Prefix-Monotonic C4 Causal-Cut LCP Delta Mounting -/

structure CutSectionEntry where
  sectionId     : Nat
  contentDigest : Nat
  corpusEpoch   : Nat
  endTokPos     : Nat
  defeated      : Bool
  shadowed      : Bool
  deriving DecidableEq, Repr

def sectionEntryReusable (m t : CutSectionEntry) : Bool :=
  (m.sectionId == t.sectionId) &&
  (m.contentDigest == t.contentDigest) &&
  (m.corpusEpoch == t.corpusEpoch) &&
  (!m.defeated) && (!m.shadowed) &&
  (!t.defeated) && (!t.shadowed)

def computeLcpLen : List CutSectionEntry → List CutSectionEntry → Nat
  | m :: ms, t :: ts =>
      if sectionEntryReusable m t then
        1 + computeLcpLen ms ts
      else
        0
  | _, _ => 0

def deltaPrefillSections (mounted target : List CutSectionEntry) : Nat :=
  target.length - computeLcpLen mounted target

def releasedGdnSlotsCount (mounted target : List CutSectionEntry) : Nat :=
  mounted.length - computeLcpLen mounted target

theorem fg1a_lcp_le_mounted (mounted target : List CutSectionEntry) :
    computeLcpLen mounted target ≤ mounted.length := by
  induction mounted generalizing target with
  | nil => simp [computeLcpLen]
  | cons m ms ih =>
      cases target with
      | nil => simp [computeLcpLen]
      | cons t ts =>
          simp only [computeLcpLen]
          split
          · have h := ih ts
            simp only [List.length_cons]
            omega
          · simp

theorem fg1a_lcp_le_target (mounted target : List CutSectionEntry) :
    computeLcpLen mounted target ≤ target.length := by
  induction mounted generalizing target with
  | nil => simp [computeLcpLen]
  | cons m ms ih =>
      cases target with
      | nil => simp [computeLcpLen]
      | cons t ts =>
          simp only [computeLcpLen]
          split
          · have h := ih ts
            simp only [List.length_cons]
            omega
          · simp

theorem fg1a_lcp_zero_on_head_mutation
    (m t : CutSectionEntry) (ms ts : List CutSectionEntry)
    (hdiff : m.sectionId ≠ t.sectionId ∨ m.contentDigest ≠ t.contentDigest ∨
             m.corpusEpoch ≠ t.corpusEpoch ∨ t.defeated = true ∨ t.shadowed = true) :
    computeLcpLen (m :: ms) (t :: ts) = 0 := by
  have hf : sectionEntryReusable m t = false := by
    unfold sectionEntryReusable
    rcases hdiff with h | h | h | h | h
    · have h1 : (m.sectionId == t.sectionId) = false := beq_false_of_ne h
      simp [h1]
    · have h1 : (m.contentDigest == t.contentDigest) = false := beq_false_of_ne h
      simp [h1]
    · have h1 : (m.corpusEpoch == t.corpusEpoch) = false := beq_false_of_ne h
      simp [h1]
    · simp [h]
    · simp [h]
  simp [computeLcpLen, hf]

theorem fg1a_lcp_prefix_all_clean_and_exact
    (mounted target : List CutSectionEntry) :
    ∀ i (hm : i < mounted.length) (ht : i < target.length),
      i < computeLcpLen mounted target →
      sectionEntryReusable (mounted.get ⟨i, hm⟩) (target.get ⟨i, ht⟩) = true := by
  induction mounted generalizing target with
  | nil =>
      intro i hm
      simp at hm
  | cons m ms ih =>
      cases target with
      | nil =>
          intro i _ ht
          simp at ht
      | cons t ts =>
          intro i hm ht hi
          simp only [computeLcpLen] at hi
          cases hre : sectionEntryReusable m t with
          | false =>
              simp [hre] at hi
          | true =>
              simp [hre] at hi
              cases i with
              | zero =>
                  simpa using hre
              | succ j =>
                  have hj : j < computeLcpLen ms ts := by omega
                  exact ih ts j (by simp at hm; omega) (by simp at ht; omega) hj

theorem fg1a_lcp_self_clean_full_reuse (xs : List CutSectionEntry)
    (hclean : ∀ e ∈ xs, e.defeated = false ∧ e.shadowed = false) :
    computeLcpLen xs xs = xs.length := by
  induction xs with
  | nil => simp [computeLcpLen]
  | cons x rest ih =>
      have hx := hclean x (by simp)
      have hre : sectionEntryReusable x x = true := by
        simp [sectionEntryReusable, hx.1, hx.2]
      have hrest := ih (fun e he => hclean e (by simp [he]))
      simp [computeLcpLen, hre, hrest]
      omega

theorem fg1a_lcp_append_zero_redundant_ancestor_prefill
    (pfx ext : List CutSectionEntry)
    (hclean : ∀ e ∈ pfx, e.defeated = false ∧ e.shadowed = false) :
    computeLcpLen pfx (pfx ++ ext) = pfx.length ∧
    deltaPrefillSections pfx (pfx ++ ext) = ext.length := by
  have hlcp : computeLcpLen pfx (pfx ++ ext) = pfx.length := by
    induction pfx with
    | nil => simp [computeLcpLen]
    | cons x rest ih =>
        have hx := hclean x (by simp)
        have hre : sectionEntryReusable x x = true := by
          simp [sectionEntryReusable, hx.1, hx.2]
        have hrest := ih (fun e he => hclean e (by simp [he]))
        simp [computeLcpLen, hre, hrest]
        omega
  refine ⟨hlcp, ?_⟩
  unfold deltaPrefillSections
  rw [hlcp, List.length_append]
  omega

theorem fg1a_gdn_slots_conservation (mounted target : List CutSectionEntry) :
    computeLcpLen mounted target + releasedGdnSlotsCount mounted target = mounted.length := by
  have hle := fg1a_lcp_le_mounted mounted target
  unfold releasedGdnSlotsCount
  omega

/-! ## 2. `FG-1b`: Model-Native Grounded Empty-Thought Closure Admissibility -/

def emptyThoughtClosureDelta
    (cutAdmitted : Bool)
    (staleInCut : Nat)
    (enableThinking : Bool)
    (hasThinkChannel : Bool)
    (promptMatchedPrefixLen : Nat)
    (noThinkSuffixLen : Nat) : Nat :=
  if cutAdmitted && (staleInCut == 0) && (!enableThinking) &&
     hasThinkChannel && (2 ≤ promptMatchedPrefixLen) &&
     (promptMatchedPrefixLen < noThinkSuffixLen)
  then noThinkSuffixLen - promptMatchedPrefixLen
  else 0

theorem fg1b_ungrounded_fail_closed
    (stale : Nat) (eth hasCh : Bool) (pm ns : Nat) :
    emptyThoughtClosureDelta false stale eth hasCh pm ns = 0 := by
  simp [emptyThoughtClosureDelta]

theorem fg1b_stale_cut_fail_closed
    (adm eth hasCh : Bool) (stale pm ns : Nat) (hStale : stale > 0) :
    emptyThoughtClosureDelta adm stale eth hasCh pm ns = 0 := by
  have hbeq : (stale == 0) = false := beq_false_of_ne (by omega)
  simp [emptyThoughtClosureDelta, hbeq]

theorem fg1b_thinking_enabled_zero_bypass
    (adm hasCh : Bool) (stale pm ns : Nat) :
    emptyThoughtClosureDelta adm stale true hasCh pm ns = 0 := by
  simp [emptyThoughtClosureDelta]

theorem fg1b_no_think_channel_zero_delta
    (adm eth : Bool) (stale pm ns : Nat) :
    emptyThoughtClosureDelta adm stale eth false pm ns = 0 := by
  simp [emptyThoughtClosureDelta]

theorem fg1b_idempotent_when_already_closed
    (adm eth hasCh : Bool) (stale pm ns : Nat) (hClosed : pm ≥ ns) :
    emptyThoughtClosureDelta adm stale eth hasCh pm ns = 0 := by
  unfold emptyThoughtClosureDelta
  have hlt : ¬ (pm < ns) := by omega
  simp [hlt]

theorem fg1b_plain_prompt_zero_false_positive
    (adm eth hasCh : Bool) (stale pm ns : Nat) (hShort : pm < 2) :
    emptyThoughtClosureDelta adm stale eth hasCh pm ns = 0 := by
  unfold emptyThoughtClosureDelta
  have hge : ¬ (2 ≤ pm) := by omega
  simp [hge]

theorem fg1b_gemma4_concrete_closure_witness :
    emptyThoughtClosureDelta true 0 false true 5 8 = 3 := by
  decide

/-! ## 3. `FG-1c`: Defeat-Fenced & Tenant-Fenced Focal Fact-Skeleton Extraction -/

def factNodeAdmissible
    (activeTenant nodeTenant : Nat)
    (isFocal defeated shadowed : Bool) : Bool :=
  (activeTenant == nodeTenant) && isFocal && (!defeated) && (!shadowed)

theorem fg1c_defeated_never_admitted
    (atnt ntnt : Nat) (foc sh : Bool) :
    factNodeAdmissible atnt ntnt foc true sh = false := by
  simp [factNodeAdmissible]

theorem fg1c_shadowed_never_admitted
    (atnt ntnt : Nat) (foc df : Bool) :
    factNodeAdmissible atnt ntnt foc df true = false := by
  simp [factNodeAdmissible]

theorem fg1c_foreign_tenant_never_admitted
    (atnt ntnt : Nat) (foc df sh : Bool) (hne : atnt ≠ ntnt) :
    factNodeAdmissible atnt ntnt foc df sh = false := by
  have hb : (atnt == ntnt) = false := beq_false_of_ne hne
  simp [factNodeAdmissible, hb]

theorem fg1c_non_focal_excluded
    (atnt ntnt : Nat) (df sh : Bool) :
    factNodeAdmissible atnt ntnt false df sh = false := by
  simp [factNodeAdmissible]

def effectiveCorpusTokenFreq (rawFreq cutIndexPasses : Nat) : Nat :=
  rawFreq * cutIndexPasses

theorem fg1c_single_pass_preserves_rarity (rawFreq rarityCap : Nat)
    (hrare : rawFreq ≤ rarityCap) :
    effectiveCorpusTokenFreq rawFreq 1 ≤ rarityCap := by
  unfold effectiveCorpusTokenFreq
  omega

theorem fg1c_double_indexing_breaks_rarity_witness :
    effectiveCorpusTokenFreq 2 1 ≤ 3 ∧ ¬ (effectiveCorpusTokenFreq 2 2 ≤ 3) := by
  decide

/-! ## 4. `FG-1d`: Topological Fact-Skeleton Tree Safety & `0-ULP` Target Verification -/

structure DraftTreeNode where
  tok    : Nat
  parent : Int
  deriving DecidableEq, Repr

def validDraftTree (nodes : List DraftTreeNode) (hwCap : Nat) : Prop :=
  1 ≤ nodes.length ∧
  nodes.length ≤ hwCap ∧
  (∀ h0 : 0 < nodes.length, nodes[0].parent = -1) ∧
  (∀ i (hi : i < nodes.length), i > 0 →
      0 ≤ nodes[i].parent ∧ nodes[i].parent < (i : Int)) ∧
  (∀ i j (hi : i < nodes.length) (hj : j < nodes.length),
      i ≠ j →
      nodes[i].parent = nodes[j].parent →
      nodes[i].tok ≠ nodes[j].tok)

def hasSibling (nodes : List DraftTreeNode) (par : Int) (tok : Nat) : Bool :=
  nodes.any (fun nd => (nd.parent == par) && (nd.tok == tok))

def appendGuardedTreeNode
    (nodes : List DraftTreeNode) (hwCap : Nat) (par : Nat) (tok : Nat) :
    List DraftTreeNode :=
  if (nodes.length < hwCap) && (par < nodes.length) &&
     (!hasSibling nodes (par : Int) tok)
  then nodes ++ [⟨tok, (par : Int)⟩]
  else nodes

theorem fg1d_root_tree_valid (rootTok hwCap : Nat) (hcap : 1 ≤ hwCap) :
    validDraftTree [⟨rootTok, -1⟩] hwCap := by
  refine ⟨by simp, by simp [hcap], ?_, ?_, ?_⟩
  · intro _; rfl
  · intro i hi hpos
    simp at hi
    omega
  · intro i j hi hj hne
    simp at hi hj
    omega

theorem fg1d_append_node_preserves_validity
    (nodes : List DraftTreeNode) (hwCap par tok : Nat)
    (hv : validDraftTree nodes hwCap) :
    validDraftTree (appendGuardedTreeNode nodes hwCap par tok) hwCap := by
  unfold appendGuardedTreeNode
  by_cases hcond : (nodes.length < hwCap) ∧ (par < nodes.length) ∧
                   (hasSibling nodes (par : Int) tok = false)
  · rcases hcond with ⟨hcap, hpar, hnosib⟩
    have hbool : ((nodes.length < hwCap) && (par < nodes.length) &&
                  (!hasSibling nodes (par : Int) tok)) = true := by
      simp [hcap, hpar, hnosib]
    simp only [hbool, ↓reduceIte]
    rcases hv with ⟨hlen1, _, hroot, hparInv, hnodup⟩
    have hnoAny : ∀ idx (hidx : idx < nodes.length),
        nodes[idx].parent = (par : Int) →
        nodes[idx].tok ≠ tok := by
      intro idx hidx hp htk
      have hmem : nodes[idx] ∈ nodes := List.getElem_mem hidx
      have hany : hasSibling nodes (par : Int) tok = true := by
        unfold hasSibling
        rw [List.any_eq_true]
        refine ⟨nodes[idx], hmem, ?_⟩
        simp [hp, htk]
      rw [hnosib] at hany
      cases hany
    refine ⟨by simp, by simp; omega, ?_, ?_, ?_⟩
    · intro h0
      have hlt : 0 < nodes.length := by omega
      rw [List.getElem_append_left hlt]
      exact hroot hlt
    · intro i hi hpos
      by_cases hilt : i < nodes.length
      · rw [List.getElem_append_left hilt]
        exact hparInv i hilt hpos
      · have hieq : i = nodes.length := by
          simp at hi
          omega
        subst hieq
        simp
        omega
    · intro i j hi hj hne hpeq
      by_cases hilt : i < nodes.length <;> by_cases hjlt : j < nodes.length
      · rw [List.getElem_append_left hilt, List.getElem_append_left hjlt] at hpeq ⊢
        exact hnodup i j hilt hjlt hne hpeq
      · have hjeq : j = nodes.length := by simp at hj; omega
        subst hjeq
        rw [List.getElem_append_left hilt] at hpeq ⊢
        simp at hpeq ⊢
        exact hnoAny i hilt hpeq
      · have hieq : i = nodes.length := by simp at hi; omega
        subst hieq
        rw [List.getElem_append_left hjlt] at hpeq ⊢
        simp at hpeq ⊢
        exact Ne.symm (hnoAny j hjlt hpeq.symm)
      · have hieq : i = nodes.length := by simp at hi; omega
        have hjeq : j = nodes.length := by simp at hj; omega
        omega
  · have hbool : ((nodes.length < hwCap) && (par < nodes.length) &&
                  (!hasSibling nodes (par : Int) tok)) = false := by
      by_cases h1 : nodes.length < hwCap
      · by_cases h2 : par < nodes.length
        · have h3 : hasSibling nodes (par : Int) tok = true := by
            cases hs : hasSibling nodes (par : Int) tok
            · exfalso; exact hcond ⟨h1, h2, hs⟩
            · rfl
          simp [h1, h2, h3]
        · simp [h1, h2]
      · simp [h1]
    simp only [hbool, Bool.false_eq_true, ↓reduceIte]
    exact hv

/-- Target-model exact `0-ULP` linear chain verification: compares each drafted
    token against `targetArgmax` along the committed prefix and ALWAYS emits the
    exact target argmax token at the first mismatch (or final bonus position). -/
def verifyDraftChainExact
    (targetArgmax : List Nat → Nat)
    (prefixToks : List Nat) : List Nat → List Nat
  | [] => [targetArgmax prefixToks]
  | d :: ds =>
      let exactTok := targetArgmax prefixToks
      if d == exactTok then
        exactTok :: verifyDraftChainExact targetArgmax (prefixToks ++ [exactTok]) ds
      else
        [exactTok]

/-- Reference autoregressive target rollout of length `k`. -/
def targetAutoRegressive
    (targetArgmax : List Nat → Nat)
    (prefixToks : List Nat) : Nat → List Nat
  | 0 => []
  | k + 1 =>
      let exactTok := targetArgmax prefixToks
      exactTok :: targetAutoRegressive targetArgmax (prefixToks ++ [exactTok]) k

theorem fg1d_zero_ulp_exact_verification
    (targetArgmax : List Nat → Nat) (prefixToks draft : List Nat) :
    let committed := verifyDraftChainExact targetArgmax prefixToks draft
    1 ≤ committed.length ∧
    committed = targetAutoRegressive targetArgmax prefixToks committed.length := by
  induction draft generalizing prefixToks with
  | nil =>
      simp [verifyDraftChainExact, targetAutoRegressive]
  | cons d ds ih =>
      simp only [verifyDraftChainExact]
      split
      · have htail := ih (prefixToks ++ [targetArgmax prefixToks])
        rcases htail with ⟨_, heq⟩
        refine ⟨by simp, ?_⟩
        simp only [List.length_cons, targetAutoRegressive]
        exact congrArg (targetArgmax prefixToks :: ·) heq
      · simp [targetAutoRegressive]

/-! ## 5. `FG-1e`: Maxwell's Demon Fact-Skeleton Online ROI Circuit-Breaker -/

def factCircuitMaxMisses : Nat := 2

def factCircuitOpen (missStreak : Nat) : Bool :=
  missStreak ≥ factCircuitMaxMisses

def updateFactMissStreak (missStreak acceptedToks : Nat) : Nat :=
  if acceptedToks ≥ 2 then 0 else missStreak + 1

def gatedFactProposalWidth (missStreak candidateWidth : Nat) : Nat :=
  if factCircuitOpen missStreak then 1 else max 1 candidateWidth

theorem fg1e_two_misses_trip_circuit (s : Nat) :
    factCircuitOpen (updateFactMissStreak (updateFactMissStreak s 1) 1) = true := by
  unfold factCircuitOpen factCircuitMaxMisses updateFactMissStreak
  simp

theorem fg1e_open_circuit_zero_spec_waste (s w : Nat) (hopen : factCircuitOpen s = true) :
    gatedFactProposalWidth s w = 1 := by
  simp [gatedFactProposalWidth, hopen]

theorem fg1e_verified_hit_resets_circuit (s acc : Nat) (hhit : acc ≥ 2) :
    updateFactMissStreak s acc = 0 ∧
    factCircuitOpen (updateFactMissStreak s acc) = false := by
  unfold updateFactMissStreak factCircuitOpen factCircuitMaxMisses
  have hcond : (acc ≥ 2) := hhit
  simp [hcond]

/-! ## 6. `[RED-NEG-FG-1..8]`: Constructive Red-Team Refutations -/

/-- `RED-NEG-FG-1`: Mutated content digest MUST break LCP reuse. -/
theorem red_neg_fg1_mutated_digest_breaks_lcp :
    let m : CutSectionEntry := ⟨10, 1111, 1, 554, false, false⟩
    let t : CutSectionEntry := ⟨10, 2222, 1, 554, false, false⟩
    computeLcpLen [m] [t] = 0 := by
  decide

/-- `RED-NEG-FG-2`: Defeated or shadowed section MUST break LCP reuse. -/
theorem red_neg_fg2_defeated_or_shadowed_breaks_lcp :
    let m  : CutSectionEntry := ⟨10, 1111, 1, 554, false, false⟩
    let td : CutSectionEntry := ⟨10, 1111, 1, 554, true,  false⟩
    let ts : CutSectionEntry := ⟨10, 1111, 1, 554, false, true⟩
    computeLcpLen [m] [td] = 0 ∧ computeLcpLen [m] [ts] = 0 := by
  decide

/-- `RED-NEG-FG-3`: Explicit `enableThinking = true` forbids empty-thought bypass. -/
theorem red_neg_fg3_thinking_enabled_forbids_bypass :
    emptyThoughtClosureDelta true 0 true true 5 8 = 0 := by
  decide

/-- `RED-NEG-FG-4`: Nonzero `staleInCut` forbids empty-thought bypass. -/
theorem red_neg_fg4_stale_cut_forbids_bypass :
    emptyThoughtClosureDelta true 1 false true 5 8 = 0 := by
  decide

/-- `RED-NEG-FG-5`: Defeated, shadowed, or foreign-tenant node MUST be excluded from Fact-Skeleton. -/
theorem red_neg_fg5_defeated_or_foreign_excluded :
    factNodeAdmissible 1 1 true true false = false ∧
    factNodeAdmissible 1 1 true false true = false ∧
    factNodeAdmissible 1 2 true false false = false := by
  decide

/-- `RED-NEG-FG-6`: Guarded tree append NEVER exceeds `hwCap` or allows duplicate siblings. -/
theorem red_neg_fg6_hw_cap_and_nodup_enforced :
    let t0 : List DraftTreeNode := [⟨10, -1⟩]
    let t1 := appendGuardedTreeNode t0 2 0 42
    let t2 := appendGuardedTreeNode t1 2 0 42
    let t3 := appendGuardedTreeNode t1 2 0 99
    t1.length = 2 ∧ t2 = t1 ∧ t3 = t1 := by
  decide

/-- `RED-NEG-FG-7`: Mismatched drafted fact token is NEVER spliced; exact target token wins. -/
theorem red_neg_fg7_unverified_draft_never_spliced :
    let targetFn : List Nat → Nat := fun _ => 777
    verifyDraftChainExact targetFn [1, 2] [999, 888] = [777] := by
  decide

/-- `RED-NEG-FG-8`: Open Maxwell circuit-breaker caps proposal width strictly to `1`. -/
theorem red_neg_fg8_maxwell_circuit_blocks_cold_prose_waste :
    gatedFactProposalWidth 2 8 = 1 := by
  decide

end Kontinuum.InferenceContextSystem.FactSeededOoppAndLcpCutSafety
