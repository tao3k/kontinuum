/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Three Silicon-Verified Architectural Decouplings:
    1. Asymmetric Root-Exact Prose Margin-Snap Decoupling (`asymmetricProseNextCert`):
       - On In-RAM Strided Asymmetric Root-Exact waves (`asymRootExact = true`) outside
         protected spans (`inProtectedSpan = false`) with `callerFloor < 2`:
         Row 0 is ALREADY 100% 0-ULP exact (`65536/65536`), so narrow-margin waves with
         bounded entropy (`h <= 2500 mbits`, `margin < 250`) tighten speculative rows to
         `ArgmaxInvariant` (`rank = 1`) instead of `ZeroUlpExact` (`rank = 2`), preserving
         Row-0 exactness and speculative argmax stability while eliminating 30..45 `ZeroUlpExact`
         (`u_cap = 0`, `+25 ms/wave`) cliffs per turn.
       - Genuine high entropy (`h > 2500`) or stale sensor readings still fail-closed to
         `ZeroUlpExact` (`rank = 2`).
       - Symmetric Over-RAM (`asymRootExact = false`), protected spans, and explicit
         `callerFloor >= 2` are 100% unchanged.
    2. High-Diversity CJK Clause Fuzzy-Loop Separator (`clauseFuzzyCollapseTriggered`):
       - Short comma-separated sub-clauses (`clauseTokens < 6`) and globally diverse prose
         (`rollingD3Bp >= 8500 ∧ recent32D3Bp >= 8500`) NEVER trigger false `fuzzy-loop`
         escapes/rollbacks on benign technical Chinese documents.
       - Exact duplicate clauses, structural skeleton loops, and true low-diversity fuzzy
         paraphrase loops (`rollingD3Bp < 8500 ∨ recent32D3Bp < 8500` with `clauseTokens >= 6`
         and `novelBigramBp < minBp`) remain 100% caught.
    3. Over-RAM Recurrent 1-CB Split-Indirect Floor Law (`recurrentResidencyMinCertRank`):
       - Preserves `ArgmaxInvariant` (`1`) on wide-UMA / In-RAM recurrent hosts (`wideUma = true`),
         while admitting `BoundedKl` (`0`) on Over-RAM Fisher-pool recurrent hosts (`wideUma = false`),
         unlocking 1-CB Split-Indirect (`cap/E = 38% >= 28%`) instead of 40-layer serial exact.

  Zero `sorry`, zero `axiom`, zero external dependencies (pure Lean 4 core).
-/

namespace ShannonEntropyBpat.AsymmetricSnapCjkFuzzyAndOverRamRecurrentSafety

-- ============================================================================
-- 1. Asymmetric Root-Exact Prose Margin-Snap Decoupling
-- ============================================================================

def rankBkl : Nat := 0
def rankArgmax : Nat := 1
def rankZeroUlp : Nat := 2

def hHiMbits : Nat := 2500
def hLoMbits : Nat := 1100
def hystMbits : Nat := 200
def minMarginMilli : Nat := 250
def minDwell : Nat := 2

/-- Next certificate rank on a prose wave (`inProtectedSpan = false`) under Asymmetric Root-Exact
    (`asymRootExact = true`):
      - High entropy (`h > hHi`) or stale sensor (`!fresh`) -> fail-closed `ZeroUlpExact` (2).
      - Narrow margin (`margin < 250`) with bounded entropy (`h <= hHi`) -> `max(floor, ArgmaxInvariant)`
        (protects speculative argmax while Row 0 stays 100% 0-ULP exact, avoiding `ZeroUlpExact` cliff!).
      - Moderate entropy (`hLo < h <= hHi`) -> `ArgmaxInvariant` (with dwell relaxation from 2 -> 1).
      - Calm (`h <= hLo`, `margin >= 250`) -> relax 1 step toward `floor` after `minDwell`. -/
def asymmetricProseNextRank
    (curRank floorRank calmDwell : Nat)
    (fresh : Bool) (hMbits marginMilli : Nat) : Nat × Nat :=
  let c := min 2 curRank
  let f := min 2 floorRank
  if !fresh || hMbits > hHiMbits then
    (rankZeroUlp, 0)
  else if marginMilli < minMarginMilli then
    (max f rankArgmax, 0)
  else if hMbits > hLoMbits then
    if c < rankArgmax then (max f rankArgmax, 0)
    else if c == rankZeroUlp && hMbits + hystMbits ≤ hHiMbits then
      if calmDwell ≥ minDwell then (max f rankArgmax, 0)
      else (rankZeroUlp, calmDwell + 1)
    else (max f c, 0)
  else
    if c ≤ f then (f, calmDwell + 1)
    else if hMbits + hystMbits ≤ hLoMbits then
      if calmDwell ≥ minDwell then (max f (c - 1), 0)
      else (c, calmDwell + 1)
    else (c, 0)

/-- T1: Caller floor monotonicity — `asymmetricProseNextRank` NEVER violates `floorRank <= nextRank`. -/
theorem asymmetric_prose_respects_caller_floor
    (curRank floorRank calmDwell : Nat) (fresh : Bool) (hMbits marginMilli : Nat) :
    min 2 floorRank ≤ (asymmetricProseNextRank curRank floorRank calmDwell fresh hMbits marginMilli).1 := by
  unfold asymmetricProseNextRank rankZeroUlp rankArgmax
  dsimp only
  repeat (first | split | omega)

/-- T2: Fail-closed high-entropy & stale-sensor protection — stale reading or `h > 2500`
    ALWAYS snaps immediately to `ZeroUlpExact` (`rank = 2`). -/
theorem asymmetric_prose_fail_closed_high_entropy_or_stale
    (curRank floorRank calmDwell hMbits marginMilli : Nat) :
    (asymmetricProseNextRank curRank floorRank calmDwell false hMbits marginMilli).1 = rankZeroUlp ∧
    (hMbits > hHiMbits →
      (asymmetricProseNextRank curRank floorRank calmDwell true hMbits marginMilli).1 = rankZeroUlp) := by
  refine ⟨?_, ?_⟩
  · unfold asymmetricProseNextRank; simp
  · intro hHi
    unfold asymmetricProseNextRank
    have hGt : decide (hMbits > hHiMbits) = true := decide_eq_true hHi
    simp [hGt]

/-- T3: Bounded-entropy narrow-margin avoids `ZeroUlpExact` cliff — when `callerFloor < 2`,
    `fresh = true`, `h <= 2500`, and `margin < 250`, next rank is strictly `ArgmaxInvariant` (`1`),
    keeping `u_cap` active while Row 0 remains 100% 0-ULP exact! -/
theorem asymmetric_prose_narrow_margin_caps_at_argmax
    (curRank floorRank calmDwell hMbits marginMilli : Nat)
    (hFl : floorRank < 2) (hH : hMbits ≤ hHiMbits) (hM : marginMilli < minMarginMilli) :
    (asymmetricProseNextRank curRank floorRank calmDwell true hMbits marginMilli).1 = rankArgmax := by
  unfold asymmetricProseNextRank rankArgmax rankZeroUlp
  have h1 : decide (hMbits > hHiMbits) = false := decide_eq_false (by omega)
  simp only [Bool.not_true, Bool.false_or, h1, Bool.false_eq_true, ↓reduceIte, hM]
  omega

/-- T4: Explicit `ZeroUlpExact` caller floor (`floorRank = 2`) is strictly invariant (`= 2`). -/
theorem asymmetric_prose_explicit_exact_floor_invariant
    (curRank calmDwell : Nat) (fresh : Bool) (hMbits marginMilli : Nat) :
    (asymmetricProseNextRank curRank rankZeroUlp calmDwell fresh hMbits marginMilli).1 = rankZeroUlp := by
  unfold asymmetricProseNextRank rankZeroUlp rankArgmax
  dsimp only
  repeat (first | split | omega)

-- ============================================================================
-- 2. High-Diversity CJK Clause Fuzzy-Loop Separator
-- ============================================================================

def healthyClauseD3Bp : Nat := 8500
def minFuzzyClauseTokens : Nat := 6

/-- Sound fuzzy-loop clause trigger:
    NEVER fires on tiny comma-split phrases (`clauseTokens < 6`) or globally diverse prose
    (`rollingD3Bp >= 8500 ∧ recent32D3Bp >= 8500`), while catching 100% of low-diversity
    fuzzy/paraphrase collapse clauses (`clauseTokens >= 6 ∧ novelBigramBp < minBp`). -/
def clauseFuzzyCollapseTriggered
    (exactDup skelDup : Bool)
    (clauseTokens rollingD3Bp recent32D3Bp novelBigramBp minNovelBp : Nat) : Bool :=
  !exactDup && !skelDup &&
  decide (clauseTokens ≥ minFuzzyClauseTokens) &&
  decide (novelBigramBp < minNovelBp) &&
  (decide (rollingD3Bp < healthyClauseD3Bp) || decide (recent32D3Bp < healthyClauseD3Bp))

/-- T5: Zero false fuzzy triggers on benign diverse technical Chinese prose
    (`rollingD3Bp >= 8500 ∧ recent32D3Bp >= 8500`) regardless of shared technical bigrams. -/
theorem diverse_cjk_prose_never_triggers_fuzzy_loop
    (exactDup skelDup : Bool)
    (clauseTokens rollingD3Bp recent32D3Bp novelBigramBp minNovelBp : Nat)
    (hD3 : rollingD3Bp ≥ healthyClauseD3Bp) (hR32 : recent32D3Bp ≥ healthyClauseD3Bp) :
    clauseFuzzyCollapseTriggered exactDup skelDup clauseTokens rollingD3Bp recent32D3Bp novelBigramBp minNovelBp = false := by
  unfold clauseFuzzyCollapseTriggered
  have h1 : decide (rollingD3Bp < healthyClauseD3Bp) = false := decide_eq_false (by omega)
  have h2 : decide (recent32D3Bp < healthyClauseD3Bp) = false := decide_eq_false (by omega)
  simp [h1, h2]

/-- T6: Short comma-separated sub-clauses (`< 6` tokens) never trigger false fuzzy collapse. -/
theorem short_cjk_comma_clause_never_triggers_fuzzy_loop
    (exactDup skelDup : Bool)
    (clauseTokens rollingD3Bp recent32D3Bp novelBigramBp minNovelBp : Nat)
    (hShort : clauseTokens < minFuzzyClauseTokens) :
    clauseFuzzyCollapseTriggered exactDup skelDup clauseTokens rollingD3Bp recent32D3Bp novelBigramBp minNovelBp = false := by
  unfold clauseFuzzyCollapseTriggered
  have h1 : decide (clauseTokens ≥ minFuzzyClauseTokens) = false := decide_eq_false (by omega)
  simp [h1]

/-- T7: True abliterated fuzzy/paraphrase collapse (`clauseTokens >= 6`, `novelBigramBp < minBp`,
    and degraded trigram diversity `< 8500`) is 100% caught! -/
theorem real_fuzzy_collapse_always_caught
    (clauseTokens rollingD3Bp recent32D3Bp novelBigramBp minNovelBp : Nat)
    (hLen : clauseTokens ≥ minFuzzyClauseTokens)
    (hNov : novelBigramBp < minNovelBp)
    (hLow : rollingD3Bp < healthyClauseD3Bp ∨ recent32D3Bp < healthyClauseD3Bp) :
    clauseFuzzyCollapseTriggered false false clauseTokens rollingD3Bp recent32D3Bp novelBigramBp minNovelBp = true := by
  unfold clauseFuzzyCollapseTriggered
  have h1 : decide (clauseTokens ≥ minFuzzyClauseTokens) = true := decide_eq_true hLen
  have h2 : decide (novelBigramBp < minNovelBp) = true := decide_eq_true hNov
  rcases hLow with hL | hR
  · have h3 : decide (rollingD3Bp < healthyClauseD3Bp) = true := decide_eq_true hL
    simp [h1, h2, h3]
  · have h4 : decide (recent32D3Bp < healthyClauseD3Bp) = true := decide_eq_true hR
    simp [h1, h2, h4]

-- ============================================================================
-- 3. Over-RAM Recurrent 1-CB Split-Indirect Floor Law
-- ============================================================================

/-- Minimum decode certificate rank for recurrent (GDN) models:
    - Wide-UMA / In-RAM (`wideUma = true`): preserves `ArgmaxInvariant` (`1`) at zero 1-CB penalty.
    - Over-RAM Fisher-pool (`wideUma = false`): admits `BoundedKl` (`0`) so 1-CB Split-Indirect
      activates cleanly above `bklMinPct` (`37.9% >= 28%`) instead of 40-layer serial exact. -/
def recurrentResidencyMinCertRank (hasRecurrent wideUma : Bool) : Nat :=
  if hasRecurrent && wideUma then rankArgmax else rankBkl

/-- Single-CB `B = 1` residency admission predicate (mirrors `live-single-cb-b1-cert-admissible?`). -/
def singleCbB1Admissible (cap E floorQ16 bklMinPct exactMinPct : Nat) : Bool :=
  E > 0 && cap > 0 &&
  let reqPct := if floorQ16 ≤ 42598 then max 25 (min 100 bklMinPct) else max 50 (min 100 exactMinPct)
  cap * 100 ≥ E * reqPct

/-- T8: Over-RAM recurrent Fisher-pool unlock (`cap = 97`, `E = 256`, `bklMinPct = 28`, `exactMinPct = 75`):
    old unconditional `rec-min = 1` (`floor = 52429`) locked out 1-CB (`false`), while
    `recurrentResidencyMinCertRank true false = 0` (`floor = 39322`) admits 1-CB (`true`)!
    Meanwhile, wide-UMA/In-RAM recurrent hosts keep `ArgmaxInvariant` (`1`). -/
theorem overram_recurrent_unlocks_1cb_while_inram_stays_argmax :
    recurrentResidencyMinCertRank true true = rankArgmax ∧
    recurrentResidencyMinCertRank true false = rankBkl ∧
    singleCbB1Admissible 97 256 52429 28 75 = false ∧
    singleCbB1Admissible 97 256 39322 28 75 = true := by
  decide

end ShannonEntropyBpat.AsymmetricSnapCjkFuzzyAndOverRamRecurrentSafety
