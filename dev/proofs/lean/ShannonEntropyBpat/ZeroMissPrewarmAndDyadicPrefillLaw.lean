/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Complete Zero-Miss Prewarm & Dyadic Small-Delta Closure:
    1. Strictly Dyadic In-RAM Small-Delta Prefill Partition (`dyadicSmallDeltaChunks`):
       decomposes every small delta `1 <= n <= 31` on In-RAM Strided into exact descending
       powers of two `{16, 8, 4, 2, 1}` with exact sum conservation, length `<= 5`, and
       100% membership in the dyadic prefill prewarm closure.
    2. In-RAM Indirect-Cache Prefill & Single-Token Pruner Body-Only Closure
       (`inramIndCachePrefillWidth`, `inramIndCacheB1PrunerAdmissible`):
       proves every dyadic small-delta chunk is covered by the prefill indirect-cache closure
       (`lm = false`, `B in {1, 2, 4, 8, 16}`) and every single-token exact-pruner body-only
       range (`opEnd = nops - 1`, `lm = false`) is strictly well-formed and disjoint from
       full-vocabulary LM-head keys (`opEnd = nops`).
    3. Super32 / Split-K Mode-Tagged Shortlist Prewarm Alignment
       (`shortlistPrewarmModeTagRequired`, `shortlistPrewarmRwTagAligned`):
       proves that wrapping shortlist indirect-cache prewarm under the Super32/Split-K mode
       tag eliminates `pos >= 128` rewriter-subtag cache misses across `{0, 256, 1088}`,
       whereas unwrapped prewarm strictly mismatches for `pos >= 128`.
-/

namespace ShannonEntropyBpat.ZeroMissPrewarmAndDyadicPrefillLaw

/-! ## Section 1: Strictly Dyadic In-RAM Small-Delta Prefill Partition -/

def dyadicBits16 (n : Nat) : List Nat :=
  let b16 := if n >= 16 then [16] else []
  let r16 := if n >= 16 then n - 16 else n
  let b8  := if r16 >= 8 then [8] else []
  let r8  := if r16 >= 8 then r16 - 8 else r16
  let b4  := if r8 >= 4 then [4] else []
  let r4  := if r8 >= 4 then r8 - 4 else r8
  let b2  := if r4 >= 2 then [2] else []
  let r2  := if r4 >= 2 then r4 - 2 else r4
  let b1  := if r2 >= 1 then [1] else []
  b16 ++ b8 ++ b4 ++ b2 ++ b1

def dyadicSmallDeltaChunks (inramStrided : Bool) (n : Nat) : List Nat :=
  if n == 0 then
    []
  else if !inramStrided || n >= 32 then
    [n]
  else
    dyadicBits16 n

def chunkSum : List Nat → Nat
  | []      => 0
  | x :: xs => x + chunkSum xs

def isDyadicPrefillWidth (w : Nat) : Bool :=
  w == 1 || w == 2 || w == 4 || w == 8 || w == 16

def allDyadicPrefill : List Nat → Bool
  | []      => true
  | x :: xs => isDyadicPrefillWidth x && allDyadicPrefill xs

theorem chunkSum_append (a b : List Nat) :
    chunkSum (a ++ b) = chunkSum a + chunkSum b := by
  induction a with
  | nil => simp [chunkSum]
  | cons x xs ih => simp [chunkSum, ih, Nat.add_assoc]

theorem allDyadicPrefill_append (a b : List Nat) :
    allDyadicPrefill (a ++ b) = (allDyadicPrefill a && allDyadicPrefill b) := by
  induction a with
  | nil => simp [allDyadicPrefill]
  | cons x xs ih => simp [allDyadicPrefill, ih, Bool.and_assoc]

/-- Theorem 1: Dyadic bits decomposition preserves exact token sum for all `n <= 31`. -/
theorem dyadic_bits16_sum_exact (n : Nat) (hn : n <= 31) :
    chunkSum (dyadicBits16 n) = n := by
  unfold dyadicBits16
  simp only [chunkSum_append]
  split <;> split <;> split <;> split <;> split <;> simp [chunkSum] <;> omega

/-- Theorem 2: `dyadicSmallDeltaChunks` conserves exact token sum for ALL `n` and both residency regimes. -/
theorem dyadic_small_delta_sum_exact (inramStrided : Bool) (n : Nat) :
    chunkSum (dyadicSmallDeltaChunks inramStrided n) = n := by
  unfold dyadicSmallDeltaChunks
  cases hn0 : (n == 0)
  · simp only [Bool.false_eq_true, ↓reduceIte]
    cases hbig : (!inramStrided || n >= 32)
    · simp only [Bool.false_eq_true, ↓reduceIte]
      have hle : n <= 31 := by
        cases inramStrided <;> simp at hbig
        omega
      exact dyadic_bits16_sum_exact n hle
    · simp [chunkSum]
  · simp at hn0
    subst hn0
    simp [chunkSum]

/-- Theorem 3: Every chunk emitted by `dyadicSmallDeltaChunks true n` (`1 <= n <= 31`) is a power of two in `{1, 2, 4, 8, 16}`. -/
theorem dyadic_small_delta_all_powers_of_two (n : Nat) (hlo : 1 <= n) (hhi : n <= 31) :
    allDyadicPrefill (dyadicSmallDeltaChunks true n) = true := by
  have hn0 : (n == 0) = false := by
    simp only [beq_eq_false_iff_ne, ne_eq]
    omega
  have hlt : (!true || decide (n >= 32)) = false := by
    simp only [Bool.not_true, Bool.false_or, decide_eq_false_iff_not]
    omega
  unfold dyadicSmallDeltaChunks
  rw [hn0, hlt]
  simp only [Bool.false_eq_true, ↓reduceIte]
  unfold dyadicBits16
  simp only [allDyadicPrefill_append]
  split <;> split <;> split <;> split <;> (try split) <;>
    simp [allDyadicPrefill, isDyadicPrefillWidth]

/-- Theorem 4: Dyadic small-delta chunk count is strictly bounded by `<= 5`. -/
theorem dyadic_small_delta_len_le_five (inramStrided : Bool) (n : Nat) :
    (dyadicSmallDeltaChunks inramStrided n).length <= 5 := by
  unfold dyadicSmallDeltaChunks
  split
  · simp
  · split
    · simp
    · unfold dyadicBits16
      simp only [List.length_append]
      split <;> split <;> split <;> split <;> split <;> simp

/-- Theorem 5: Over-RAM or `n >= 32` is never split (`length = 1`). -/
theorem dyadic_small_delta_preserves_overram_or_large (inramStrided : Bool) (n : Nat)
    (hpos : n >= 1) (hcond : inramStrided = false ∨ n >= 32) :
    dyadicSmallDeltaChunks inramStrided n = [n] := by
  have hn0 : (n == 0) = false := by
    simp only [beq_eq_false_iff_ne, ne_eq]
    omega
  unfold dyadicSmallDeltaChunks
  rw [hn0]
  simp only [Bool.false_eq_true, ↓reduceIte]
  cases hcond with
  | inl hf =>
    subst hf
    simp
  | inr hge =>
    have hd : decide (n >= 32) = true := by
      simp only [decide_eq_true_eq]
      exact hge
    simp [hd]

/-- Theorem 6: Concrete regression boundaries `15 -> [8, 4, 2, 1]`, `23 -> [16, 4, 2, 1]`, `25 -> [16, 8, 1]`, `28 -> [16, 8, 4]`. -/
theorem dyadic_small_delta_canonical_examples :
    dyadicSmallDeltaChunks true 15 = [8, 4, 2, 1] ∧
    dyadicSmallDeltaChunks true 23 = [16, 4, 2, 1] ∧
    dyadicSmallDeltaChunks true 25 = [16, 8, 1] ∧
    dyadicSmallDeltaChunks true 28 = [16, 8, 4] := by
  decide

/-! ## Section 2: In-RAM Indirect-Cache Prefill & Single-Token Pruner Body-Only Closure -/

def inramIndCachePrefillWidth (inramStrided : Bool) (w : Nat) : Bool :=
  inramStrided && isDyadicPrefillWidth w

def inramIndCacheB1PrunerAdmissible (inramStrided : Bool) (nops : Nat) : Bool :=
  inramStrided && decide (nops > 1)

def b1PrunerBodyOpEnd (nops : Nat) : Nat :=
  nops - 1

/-- Theorem 7: Every chunk produced by `dyadicSmallDeltaChunks true n` (`1 <= n <= 31`) is covered by `inramIndCachePrefillWidth`. -/
theorem dyadic_prefill_complete_ind_cache_closure (n w : Nat)
    (hlo : 1 <= n) (hhi : n <= 31)
    (hmem : w ∈ dyadicSmallDeltaChunks true n) :
    inramIndCachePrefillWidth true w = true := by
  have hall := dyadic_small_delta_all_powers_of_two n hlo hhi
  have haux : ∀ (xs : List Nat), allDyadicPrefill xs = true → ∀ y ∈ xs, isDyadicPrefillWidth y = true := by
    intro xs
    induction xs with
    | nil => intro _ y hy; cases hy
    | cons a as ih =>
      intro ha y hy
      simp only [allDyadicPrefill, Bool.and_eq_true] at ha
      cases hy with
      | head => exact ha.1
      | tail _ ht => exact ih ha.2 y ht
  unfold inramIndCachePrefillWidth
  simp only [Bool.true_and]
  exact haux _ hall w hmem

/-- Theorem 8: Admissible `B = 1` pruner body-only key has `1 <= opEnd < nops`, strictly disjoint from full LM-head `nops`. -/
theorem b1_pruner_body_op_end_strictly_disjoint (nops : Nat)
    (hadm : inramIndCacheB1PrunerAdmissible true nops = true) :
    1 <= b1PrunerBodyOpEnd nops ∧ b1PrunerBodyOpEnd nops < nops := by
  unfold inramIndCacheB1PrunerAdmissible at hadm
  simp only [Bool.true_and, decide_eq_true_eq] at hadm
  unfold b1PrunerBodyOpEnd
  omega

/-- Theorem 9: Over-RAM never admits In-RAM prefill or `B = 1` pruner indirect-cache closure. -/
theorem overram_never_admits_inram_ind_cache (w nops : Nat) :
    inramIndCachePrefillWidth false w = false ∧
    inramIndCacheB1PrunerAdmissible false nops = false := by
  simp [inramIndCachePrefillWidth, inramIndCacheB1PrunerAdmissible]

/-! ## Section 3: Super32 / Split-K Mode-Tagged Shortlist Prewarm Alignment -/

/-- Canonical rewriter-subtag regime indexed by KV position:
    `0` = bypass (`pos < 128`), `1` = Super32 (`128 <= pos < 1024`), `2` = Split-K (`pos >= 1024`). -/
def expectedPosRwTag (cs32Active : Bool) (pos : Nat) : Nat :=
  if !cs32Active then
    0
  else if pos >= 1024 then
    2
  else if pos >= 128 then
    1
  else
    0

def shortlistPrewarmModeTagRequired (cs32Active : Bool) (pos : Nat) : Bool :=
  cs32Active && decide (pos >= 128)

def compiledShortlistRwTag (cs32Active : Bool) (modeTagWrapped : Bool) (pos : Nat) : Nat :=
  if modeTagWrapped then expectedPosRwTag cs32Active pos else 0

def shortlistPrewarmKeyAligned (cs32Active : Bool) (modeTagWrapped : Bool) (pos : Nat) : Bool :=
  compiledShortlistRwTag cs32Active modeTagWrapped pos == expectedPosRwTag cs32Active pos

/-- Theorem 10: Wrapping shortlist prewarm under Super32/Split-K mode tag guarantees 100% key alignment at ALL positions. -/
theorem shortlist_mode_tag_guarantees_alignment (cs32Active : Bool) (pos : Nat) :
    shortlistPrewarmKeyAligned cs32Active true pos = true := by
  simp [shortlistPrewarmKeyAligned, compiledShortlistRwTag]

/-- Theorem 11: When `cs32Active = true` and `pos >= 128` (including `pos = 256` and `pos = 1088`),
    unwrapped shortlist prewarm STRICTLY mismatches the live rewriter-subtag! -/
theorem shortlist_unwrapped_strictly_mismatches_above_128 (pos : Nat) (hge : pos >= 128) :
    shortlistPrewarmKeyAligned true false pos = false := by
  unfold shortlistPrewarmKeyAligned compiledShortlistRwTag expectedPosRwTag
  simp only [Bool.false_eq_true, ↓reduceIte, Bool.not_true]
  split
  · decide
  · simp

/-- Theorem 12: Concrete canonical prewarm positions `{0, 256, 1088}` under `cs32Active = true`:
    wrapped aligns all three, whereas unwrapped misses both `256` and `1088`. -/
theorem shortlist_canonical_positions_sound :
    shortlistPrewarmKeyAligned true true 0 = true ∧
    shortlistPrewarmKeyAligned true true 256 = true ∧
    shortlistPrewarmKeyAligned true true 1088 = true ∧
    shortlistPrewarmKeyAligned true false 256 = false ∧
    shortlistPrewarmKeyAligned true false 1088 = false ∧
    shortlistPrewarmModeTagRequired true 256 = true ∧
    shortlistPrewarmModeTagRequired true 1088 = true := by
  decide

/-! ## Section 4: Prefill Zero-ULP Certificate Purity & Linear-Plan Key Alignment -/

def inramPrefillEffectiveCertRank (lm : Bool) (opEnd nops rawRank : Nat) : Nat :=
  if !lm && opEnd == nops then 2 else rawRank

def prefillPlanLinearFlag (hasTreePlan : Bool) : Bool :=
  !hasTreePlan

def prefillIndCacheKeyAligned (prewarmLin : Bool) (hasTreePlan : Bool)
    (lm : Bool) (opEnd nops rawRank : Nat) : Bool :=
  (prewarmLin == prefillPlanLinearFlag hasTreePlan) &&
  (inramPrefillEffectiveCertRank lm opEnd nops rawRank == 2)

/-- Theorem 13: Prompt prefill (`lm = false`, `opEnd = nops`) ALWAYS enforces `ZeroUlpExact` (`rank = 2`),
    immune to stale `BoundedKl` (`0`) or `ArgmaxInvariant` (`1`) left over from a prior turn. -/
theorem prefill_always_enforces_zero_ulp_exact (nops rawRank : Nat) :
    inramPrefillEffectiveCertRank false nops nops rawRank = 2 := by
  simp [inramPrefillEffectiveCertRank]

/-- Theorem 14: Pruner body-only decode (`lm = false`, `opEnd < nops`) preserves caller `rawRank`. -/
theorem pruner_body_preserves_caller_cert_rank (opEnd nops rawRank : Nat) (hlt : opEnd < nops) :
    inramPrefillEffectiveCertRank false opEnd nops rawRank = rawRank := by
  have hne : (opEnd == nops) = false := by
    simp only [beq_eq_false_iff_ne, ne_eq]
    omega
  simp [inramPrefillEffectiveCertRank, hne]

/-- Theorem 15: Prewarming prefill tapes with `lin = true` aligns 100% with linear prefill (`hasTreePlan = false`),
    whereas `lin = false` strictly mismatches. -/
theorem prefill_linear_prewarm_key_alignment (nops rawRank : Nat) :
    prefillIndCacheKeyAligned true false false nops nops rawRank = true ∧
    prefillIndCacheKeyAligned false false false nops nops rawRank = false := by
  simp [prefillIndCacheKeyAligned, prefillPlanLinearFlag, inramPrefillEffectiveCertRank]

end ShannonEntropyBpat.ZeroMissPrewarmAndDyadicPrefillLaw
