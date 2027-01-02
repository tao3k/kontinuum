/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Safety Proofs for Engineering Rules & POO Policies `ND-6a..6e`:
Lossless Granular ORG Plain-List Partitioning & Shannon Self-Information
Selective Unfold, Prompt-Embedded Value Novelty Guard (`H(V|Q) > 0`),
Bounded Defeat-Fenced BPE Cold-Tail Sub-Slices, Monotonic Cross-Cut & Honest
M-Cone Wave Accounting, and Multi-Clause Style Arity Generalization
(`GranularListFoldAndColdSubsliceSafety.lean`).

These engineering rules and POO policies serve authoritative scientific laws
(Shannon Self-Information & Conditional Entropy, Lossless Algebraic
Partitioning, Causal Isolation, and Honest Wall/Wave Conservation).

Strictly Pure Lean 4 (`-DwarningAsError=true`, `0 sorry`, `0 axiom`, ZERO Mathlib).
-/

namespace Kontinuum.InferenceContextSystem.GranularListFoldAndColdSubsliceSafety

/-- Lists with at most 8 items stay 1 atomic block; larger lists partition into sibling chunks. -/
def ND6_MIN_LIST_SPLIT_ITEMS : Nat := 8

/-- Maximum foldable child blocks per section bitmask (`SF-1a`). -/
def ND6_MAX_FOLDABLE_BLOCKS : Nat := 28

/-- Maximum bounded defeat-fenced cold-tail BPE sub-slice sequences seeded per turn. -/
def ND6_MAX_COLD_SUBSLICE_SEEDS : Nat := 8

/-- Minimum key word count to derive a 1-word head-trimmed start-of-turn BPE sub-slice. -/
def ND6_MIN_HEAD_TRIM_WORDS : Nat := 3

/-! ## 1. Pure Mathematical Decision Functions (Bit-Identical to Scheme Tier-1 SSOT) -/

/-- `ND-6a`: Adaptive lossless sibling chunk count for an ORG plain-list. -/
def nd6ListChunkCount (itemCount remSlots : Nat) : Nat :=
  if itemCount = 0 ∨ remSlots = 0 then 0
  else if itemCount ≤ ND6_MIN_LIST_SPLIT_ITEMS then 1
  else Nat.min itemCount remSlots

/-- `ND-6a`: Ceiling chunk size `ceil(itemCount / chunkCount)` covering all items losslessly. -/
def nd6ListChunkSize (itemCount chunkCount : Nat) : Nat :=
  if chunkCount = 0 then 0
  else (itemCount + chunkCount - 1) / chunkCount

/-- `ND-6a`: Positive Shannon self-information selectivity (`I(t) = log2(M / df) > 0`). -/
def nd6TermIsSelective (df siblingCount : Nat) : Bool :=
  (1 ≤ df) && (df < siblingCount)

/-- `ND-6a`: Zero-silent-omission selective sibling unfold with fail-closed universal fallback. -/
def nd6SiblingChunkUnfold
    (forceAll proseStarved : Bool)
    (selTermCount itemSelHits itemAnyHits : Nat) : Bool :=
  forceAll || proseStarved ||
    (if selTermCount > 0 then itemSelHits > 0 else itemAnyHits > 0)

/-- `ND-6b`: Conditional novelty guard `H(V | Q) > 0`: block Cold-FPV when all ranked
    focal clause values are already embedded verbatim in the query prompt. -/
def nd6ColdFpvPromptNoveltyAdmissible (rankedCount embeddedValCount : Nat) : Bool :=
  (rankedCount > 0) && (embeddedValCount < rankedCount)

/-- `ND-6c`: Defeat-fenced, ring-synced, bounded cold-tail BPE sub-slice seeding guard. -/
def nd6ColdSubsliceAdmissible
    (warmHit enableThinking hasPle cutAdmitted ringSynced : Bool)
    (staleInCut rankedCount embeddedValCount seedCount : Nat) : Bool :=
  (!warmHit) &&
  (!enableThinking) &&
  (!hasPle) &&
  cutAdmitted &&
  ringSynced &&
  (staleInCut == 0) &&
  nd6ColdFpvPromptNoveltyAdmissible rankedCount embeddedValCount &&
  (seedCount > 0) &&
  (seedCount ≤ ND6_MAX_COLD_SUBSLICE_SEEDS)

/-- `ND-6c`: Pure structural 1-word head-trim admissibility (`wordCount >= 3`). -/
def nd6HeadTrimAdmissible (wordCount : Nat) : Bool :=
  wordCount ≥ ND6_MIN_HEAD_TRIM_WORDS

/-- `ND-6d`: Monotonic cross-cut wave delta preserving exact count across `lcp = 0` resets. -/
def nd6MonotonicWaveDelta (w0 w1 : Nat) : Nat :=
  if w1 ≥ w0 then w1 - w0 else w1

/-- `ND-6d`: Honest total M-Cone GPU wave count including shared-LCP fold & all stem-tail waves. -/
def nd6HonestMconeTotalWaves (folded : Bool) (mimoTotalWaves : Nat) : Nat :=
  (if folded then 1 else 0) + mimoTotalWaves

/-- `ND-6e`: Zero-value-leakage multi-clause style arity generalization (`1 <-> 1`, `>=2 <-> >=2`). -/
def nd6MultiClauseStyleReusable
    (tplModelFp curModelFp tplTenant curTenant tplArity reqArity : Nat)
    (tplThinking curThinking carriesRawValues : Bool) : Bool :=
  (!carriesRawValues) &&
  (tplModelFp == curModelFp) &&
  (tplTenant == curTenant) &&
  (tplThinking == curThinking) &&
  (tplArity ≥ 1) &&
  (reqArity ≥ 1) &&
  ((tplArity == 1 && reqArity == 1) || (tplArity ≥ 2 && reqArity ≥ 2))

/-! ## 2. Twelve Unbounded Positive Safety & Conservation Theorems -/

/-- Theorem 1 (`ND-6a`): Granular chunk count never exceeds remaining bitmask slots or items. -/
theorem nd6_chunk_count_bounded (itemCount remSlots : Nat) :
    nd6ListChunkCount itemCount remSlots ≤ remSlots ∧
    nd6ListChunkCount itemCount remSlots ≤ itemCount := by
  unfold nd6ListChunkCount ND6_MIN_LIST_SPLIT_ITEMS
  split
  · constructor <;> omega
  · split
    · constructor <;> omega
    · simp only [Nat.min_def]
      split <;> constructor <;> omega

/-- Theorem 2 (`ND-6a`): Small plain-lists (`1 <= N <= 8`) stay 1 atomic block. -/
theorem nd6_small_list_backward_compat (itemCount remSlots : Nat)
    (hPos : 1 ≤ itemCount) (hSmall : itemCount ≤ ND6_MIN_LIST_SPLIT_ITEMS) (hRem : 1 ≤ remSlots) :
    nd6ListChunkCount itemCount remSlots = 1 := by
  unfold nd6ListChunkCount ND6_MIN_LIST_SPLIT_ITEMS at *
  have hne : ¬(itemCount = 0 ∨ remSlots = 0) := by omega
  simp [hne, hSmall]

/-- Theorem 3 (`ND-6a`): Lossless cover: `chunkCount * chunkSize >= itemCount` for all `N, R >= 1`. -/
theorem nd6_chunk_partition_covers_all_items (itemCount remSlots : Nat)
    (hItem : 1 ≤ itemCount) (hRem : 1 ≤ remSlots) :
    let c := nd6ListChunkCount itemCount remSlots
    c ≥ 1 ∧ c * nd6ListChunkSize itemCount c ≥ itemCount := by
  have hcPos : nd6ListChunkCount itemCount remSlots ≥ 1 := by
    unfold nd6ListChunkCount ND6_MIN_LIST_SPLIT_ITEMS
    split
    · omega
    · split
      · omega
      · simp only [Nat.min_def]
        split <;> omega
  refine ⟨hcPos, ?_⟩
  generalize nd6ListChunkCount itemCount remSlots = c at hcPos ⊢
  unfold nd6ListChunkSize
  have hne : c ≠ 0 := by omega
  simp only [hne, ↓reduceIte]
  have hmod : (itemCount + c - 1) % c < c := Nat.mod_lt _ hcPos
  have hdiv : c * ((itemCount + c - 1) / c) + (itemCount + c - 1) % c = itemCount + c - 1 :=
    Nat.div_add_mod (itemCount + c - 1) c
  omega

/-- Theorem 4 (`ND-6a`): Selective unfold guarantees zero silent omission for any selective hit. -/
theorem nd6_selective_unfold_zero_omission
    (forceAll proseStarved : Bool) (selTermCount itemSelHits itemAnyHits : Nat)
    (hSel : selTermCount > 0) (hHit : itemSelHits > 0) :
    nd6SiblingChunkUnfold forceAll proseStarved selTermCount itemSelHits itemAnyHits = true := by
  unfold nd6SiblingChunkUnfold
  have h1 : decide (itemSelHits > 0) = true := decide_eq_true hHit
  split
  · simp [h1]
  · omega

/-- Theorem 5 (`ND-6a`): Universal query (`selTermCount = 0`) fails closed and unfolds all matches. -/
theorem nd6_universal_query_fail_closed_unfold
    (forceAll proseStarved : Bool) (itemSelHits itemAnyHits : Nat)
    (hAny : itemAnyHits > 0) :
    nd6SiblingChunkUnfold forceAll proseStarved 0 itemSelHits itemAnyHits = true := by
  unfold nd6SiblingChunkUnfold
  have h1 : decide (itemAnyHits > 0) = true := decide_eq_true hAny
  simp [h1]

/-- Theorem 6 (`ND-6a`): Selective query prunes non-selective sibling chunks (`I(t) = 0` noise). -/
theorem nd6_selective_unfold_prunes_common_noise
    (selTermCount itemAnyHits : Nat) (hSel : selTermCount > 0) :
    nd6SiblingChunkUnfold false false selTermCount 0 itemAnyHits = false := by
  unfold nd6SiblingChunkUnfold
  split
  · simp
  · omega

/-- Theorem 7 (`ND-6b`): Zero conditional novelty (`embedded >= ranked`) unconditionally blocks Cold-FPV. -/
theorem nd6_embedded_values_zero_novelty_blocks_cold_fpv
    (rankedCount embeddedValCount : Nat) (hEmb : embeddedValCount ≥ rankedCount) :
    nd6ColdFpvPromptNoveltyAdmissible rankedCount embeddedValCount = false := by
  unfold nd6ColdFpvPromptNoveltyAdmissible
  cases h : decide (rankedCount > 0)
  · simp
  · have hlt : decide (embeddedValCount < rankedCount) = false := decide_eq_false (by omega)
    simp [hlt]

/-- Theorem 8 (`ND-6c`): Admissible cold sub-slice seeding implies clean defeat-free, ring-synced,
    bounded, non-warm, non-thinking, non-PLE, positive-novelty invariants. -/
theorem nd6_cold_subslice_safety_invariants
    (warmHit enableThinking hasPle cutAdmitted ringSynced : Bool)
    (staleInCut rankedCount embeddedValCount seedCount : Nat)
    (hAdm : nd6ColdSubsliceAdmissible warmHit enableThinking hasPle cutAdmitted ringSynced
              staleInCut rankedCount embeddedValCount seedCount = true) :
    warmHit = false ∧ enableThinking = false ∧ hasPle = false ∧
    cutAdmitted = true ∧ ringSynced = true ∧ staleInCut = 0 ∧
    embeddedValCount < rankedCount ∧ 1 ≤ seedCount ∧ seedCount ≤ ND6_MAX_COLD_SUBSLICE_SEEDS := by
  unfold nd6ColdSubsliceAdmissible nd6ColdFpvPromptNoveltyAdmissible ND6_MAX_COLD_SUBSLICE_SEEDS at hAdm
  simp only [Bool.and_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at hAdm
  rcases hAdm with ⟨⟨⟨⟨⟨⟨⟨⟨hW, hT⟩, hP⟩, hC⟩, hR⟩, hS⟩, ⟨hRk, hEmb⟩⟩, hSeedPos⟩, hSeedCap⟩
  exact ⟨hW, hT, hP, hC, hR, hS, hEmb, hSeedPos, hSeedCap⟩

/-- Theorem 9 (`ND-6d`): Monotonic cross-cut wave delta is exact both without and across cut resets. -/
theorem nd6_monotonic_wave_delta_exact (w0 w1 : Nat) :
    (w1 ≥ w0 → nd6MonotonicWaveDelta w0 w1 = w1 - w0) ∧
    (w1 < w0 → nd6MonotonicWaveDelta w0 w1 = w1) := by
  unfold nd6MonotonicWaveDelta
  constructor
  · intro h; split <;> omega
  · intro h; split <;> omega

/-- Theorem 10 (`ND-6d`): Honest M-Cone total wave count never hides stem-tail waves. -/
theorem nd6_honest_mcone_waves_dominates_decode
    (folded : Bool) (mimoDecodeWaves mimoTotalWaves : Nat)
    (hLe : mimoDecodeWaves ≤ mimoTotalWaves) :
    nd6HonestMconeTotalWaves folded mimoTotalWaves ≥ (if folded then 1 else 0) + mimoDecodeWaves := by
  unfold nd6HonestMconeTotalWaves
  omega

/-- Theorem 11 (`ND-6e`): Multi-clause style templates generalize across arities `>= 2`
    under strict model/tenant/thinking/zero-value fencing. -/
theorem nd6_multiclause_arity_generalizes
    (mfp ten tplArity reqArity : Nat) (th : Bool)
    (hTpl : tplArity ≥ 2) (hReq : reqArity ≥ 2) :
    nd6MultiClauseStyleReusable mfp mfp ten ten tplArity reqArity th th false = true := by
  unfold nd6MultiClauseStyleReusable
  have h1 : decide (tplArity ≥ 1) = true := decide_eq_true (by omega)
  have h2 : decide (reqArity ≥ 1) = true := decide_eq_true (by omega)
  have h3 : decide (tplArity ≥ 2) = true := decide_eq_true hTpl
  have h4 : decide (reqArity ≥ 2) = true := decide_eq_true hReq
  simp [h1, h2, h3, h4]

/-- Theorem 12 (`ND-6e`): Single-clause (`m = 1`) and multi-clause (`m >= 2`) templates remain
    strictly isolated, and raw-value-carrying or cross-tenant templates always fail closed. -/
theorem nd6_style_isolation_and_zero_leakage
    (tplMfp curMfp tplTen curTen tplArity reqArity : Nat)
    (tplTh curTh carriesRaw : Bool)
    (hAdm : nd6MultiClauseStyleReusable tplMfp curMfp tplTen curTen tplArity reqArity
              tplTh curTh carriesRaw = true) :
    carriesRaw = false ∧ tplMfp = curMfp ∧ tplTen = curTen ∧ tplTh = curTh ∧
    (tplArity = 1 ↔ reqArity = 1) := by
  unfold nd6MultiClauseStyleReusable at hAdm
  simp only [Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at hAdm
  rcases hAdm with ⟨⟨⟨⟨⟨⟨hRaw, hM⟩, hT⟩, hTh⟩, hA1⟩, hA2⟩, hAr⟩
  refine ⟨hRaw, hM, hT, hTh, ?_⟩
  rcases hAr with ⟨h1, h2⟩ | ⟨h1, h2⟩
  · constructor <;> intro _ <;> omega
  · constructor <;> intro h <;> omega

/-! ## 3. Eight Constructive Refutations (`red_neg_nd6_1..8`) -/

/-- `[RED-NEG-ND6-1]`: 24-item inspection list with 2 selective matches (`df = 2 < 24`) unfolds
    chunks selectively instead of forcing monolithic 1-block 24-item bloat. -/
theorem red_neg_nd6_1_monolithic_list_bloat :
    nd6ListChunkCount 24 27 = 24 ∧
    nd6TermIsSelective 2 24 = true ∧
    nd6TermIsSelective 24 24 = false ∧
    nd6SiblingChunkUnfold false false 2 0 3 = false := by
  decide

/-- `[RED-NEG-ND6-2]`: Dropping universal fallback (`selTermCount = 0`) would omit matching items,
    whereas `nd6SiblingChunkUnfold` fails closed to `true`. -/
theorem red_neg_nd6_2_universal_query_no_omission :
    nd6SiblingChunkUnfold false false 0 0 2 = true := by
  decide

/-- `[RED-NEG-ND6-3]`: Synthesis prompt with all ranked values embedded (`H(V|Q) = 0`) is rejected. -/
theorem red_neg_nd6_3_embedded_value_cold_fpv_blocked :
    nd6ColdFpvPromptNoveltyAdmissible 2 2 = false := by
  decide

/-- `[RED-NEG-ND6-4]`: Stale cut or unsynced ring tail blocks cold sub-slice seeding. -/
theorem red_neg_nd6_4_stale_or_unsynced_subslice_blocked :
    nd6ColdSubsliceAdmissible false false false true true 1 2 0 4 = false ∧
    nd6ColdSubsliceAdmissible false false false true false 0 2 0 4 = false := by
  decide

/-- `[RED-NEG-ND6-5]`: Excessive sub-slice seed count (`9 > 8`), thinking, or PLE blocks seeding. -/
theorem red_neg_nd6_5_cap_thinking_ple_blocked :
    nd6ColdSubsliceAdmissible false false false true true 0 2 0 9 = false ∧
    nd6ColdSubsliceAdmissible false true false true true 0 2 0 4 = false ∧
    nd6ColdSubsliceAdmissible false false true true true 0 2 0 4 = false := by
  decide

/-- `[RED-NEG-ND6-6]`: Cross-cut reset (`w0 = 16 -> w1 = 3`) preserves `3` waves instead of clamping to `0`. -/
theorem red_neg_nd6_6_reset_wave_delta_preserved :
    nd6MonotonicWaveDelta 16 3 = 3 := by
  decide

/-- `[RED-NEG-ND6-7]`: Honest M-Cone total waves strictly exposes all `7` hidden stem-tail waves. -/
theorem red_neg_nd6_7_no_hidden_stem_tail_waves :
    nd6HonestMconeTotalWaves true 25 = 26 ∧
    nd6HonestMconeTotalWaves true 25 > nd6HonestMconeTotalWaves true 18 := by
  decide

/-- `[RED-NEG-ND6-8]`: Cross-tenant, raw-value, or `1 <-> 2` arity style reuse fails closed. -/
theorem red_neg_nd6_8_style_fence_violations_rejected :
    nd6MultiClauseStyleReusable 7 7 1 2 2 3 false false false = false ∧
    nd6MultiClauseStyleReusable 7 7 1 1 2 3 false false true = false ∧
    nd6MultiClauseStyleReusable 7 7 1 1 1 2 false false false = false := by
  decide

end Kontinuum.InferenceContextSystem.GranularListFoldAndColdSubsliceSafety
