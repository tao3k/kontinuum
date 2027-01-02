import LeanPoo.Verification.AlgorithmicRefutation
import BeyondTransformerEdvm.QuaternaryGpuManifoldAndL0MorphismLaw
import BeyondTransformerEdvm.Bucket3GpuFailoverAndHeterogeneousFederationLaw

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Constitution for Exact `1`-Threadgroup Targeted LM-Head Shortlist
`Tier-C` Margin Probing, True Cross-Vocabulary Multi-Token Lemma Sequence
Re-Anchoring, and Live OpenAI `/v1/chat/completions` Dual-Epoch Federated
`L0` TLB Promotion
(`dev/proofs/lean/BeyondTransformerEdvm/CrossVocabTargetedMarginAndFederatedL0Law.lean`).

Covers four mechanized laws (`XVF-1 .. XVF-4`) plus two constructive refutations
via `LeanPoo.Verification.AlgorithmicRefutation.refuteOptimization_disproves`.
Zero `sorry`, zero custom `axiom`.
-/

namespace BeyondTransformerEdvm.CrossVocabTargetedMarginAndFederatedL0Law

open LeanPoo.Verification
open BeyondTransformerEdvm.QuaternaryGpuManifoldAndL0MorphismLaw
open BeyondTransformerEdvm.Bucket3GpuFailoverAndHeterogeneousFederationLaw

def TARGETED_LMHEAD_BLOCK_WIDTH : Nat := 16
def CROSS_VOCAB_MAX_LEMMA_TOKENS : Nat := 64

/-! ## `XVF-1`: Exact `1`-Threadgroup Targeted LM-Head Margin Decomposition Law -/

/-- Exact dispatch mode selector for `1`-Threadgroup `mg_lmhead_shortlist` margin probing:
    - `0` = fail-closed reject (`vocabSize < 2`, `blockWidth = 0`, or out-of-range token)
    - `1` = non-Top-1 single-row probe (`targetTok ≠ top1Tok`: `margin = z[t*] - z[top1]`)
    - `2` = Top-1 intra-block sibling + inter-block `blk_val` probe (`targetTok = top1Tok`). -/
def targetedMarginProbeMode
    (targetTok top1Tok vocabSize blockWidth : Nat) : Nat :=
  if decide (2 <= vocabSize) &&
     decide (0 < blockWidth) &&
     decide (targetTok < vocabSize) &&
     decide (top1Tok < vocabSize) then
    if targetTok == top1Tok then 2 else 1
  else
    0

/-- `XVF-1a`: Out-of-range target or Top-1 token is always rejected fail-closed (`0`). -/
theorem targeted_probe_rejects_oob_token
    (targetTok top1Tok vocabSize blockWidth : Nat)
    (hOob : vocabSize <= targetTok) :
    targetedMarginProbeMode targetTok top1Tok vocabSize blockWidth = 0 := by
  unfold targetedMarginProbeMode
  have hFalse : decide (targetTok < vocabSize) = false := decide_eq_false (Nat.not_lt.mpr hOob)
  simp [hFalse]

/-- `XVF-1b`: Exact algebraic equivalence for Case 1 (`t* ≠ t1`):
    when `t1` achieves the global vocabulary maximum (`∀ v, z v <= z t1`) and `t* ≠ t1`,
    any other vocabulary token `v ≠ t*` satisfies `z v <= z t1`, so `z t1` IS the exact
    runner-up maximum `max_{v ≠ t*} z v` (`0` full-vocab scan required). -/
theorem targeted_margin_non_top1_exact
    (V : Nat) (z : Fin V → Int) (tStar t1 : Fin V)
    (hMax : ∀ v : Fin V, z v <= z t1)
    (hNe : t1 ≠ tStar) :
    (∀ v : Fin V, v ≠ tStar → z v <= z t1) ∧
    (∃ w : Fin V, w ≠ tStar ∧ z w = z t1) := by
  exact ⟨fun v _ => hMax v, ⟨t1, hNe, rfl⟩⟩

/-- `XVF-1c`: Exact algebraic partition for Case 2 (`t* = t1`):
    every vocabulary token `v ≠ t*` belongs either to a disjoint block `v / W ≠ t* / W`
    (bounded by inter-block `blk_val` maximum `z wOut`) OR to the same `W`-token block
    `v / W = t* / W ∧ v ≠ t*` (bounded by the `<= W - 1` intra-block sibling shortlist `z wSib`).
    Hence `max (z wOut) (z wSib)` equals the EXACT full-vocabulary runner-up `max_{v ≠ t*} z v`. -/
theorem targeted_margin_top1_exact_from_witnesses
    (V W : Nat) (z : Fin V → Int) (tStar wOut wSib : Fin V)
    (hOutNe : wOut ≠ tStar)
    (hSibNe : wSib ≠ tStar)
    (hOutUpper : ∀ v : Fin V, v.val / W ≠ tStar.val / W → z v <= z wOut)
    (hSibUpper : ∀ v : Fin V, v.val / W = tStar.val / W → v ≠ tStar → z v <= z wSib) :
    (∀ v : Fin V, v ≠ tStar → z v <= max (z wOut) (z wSib)) ∧
    (∃ w : Fin V, w ≠ tStar ∧ z w = max (z wOut) (z wSib)) := by
  constructor
  · intro v hNe
    by_cases hBlk : v.val / W = tStar.val / W
    · have h1 := hSibUpper v hBlk hNe; omega
    · have h1 := hOutUpper v hBlk; omega
  · by_cases hLe : z wOut <= z wSib
    · exact ⟨wSib, hSibNe, by omega⟩
    · exact ⟨wOut, hOutNe, by omega⟩

/-- `XVF-1d`: When `t*` lies in the sole block (or singleton block edge), intra-block
    siblings alone or inter-block maxima alone remain exact without reading full `V`. -/
theorem targeted_margin_top1_single_block_exact
    (V W : Nat) (z : Fin V → Int) (tStar wSib : Fin V)
    (hSingle : ∀ v : Fin V, v.val / W = tStar.val / W)
    (hSibNe : wSib ≠ tStar)
    (hSibUpper : ∀ v : Fin V, v ≠ tStar → z v <= z wSib) :
    (∀ v : Fin V, v ≠ tStar → z v <= z wSib) ∧
    (∃ w : Fin V, w ≠ tStar ∧ z w = z wSib) := by
  have _ := hSingle
  exact ⟨hSibUpper, ⟨wSib, hSibNe, rfl⟩⟩

/-! ## `XVF-2`: Cross-Vocabulary Multi-Token Worst-Case Margin & Fail-Fast Byzantine Short-Circuit -/

/-- Packed step accumulator for cross-vocabulary multi-token sequence verification:
    - Computes running worst-case biased margin `nextMin = min(prev, cur)` (or `cur` on token 0).
    - Sets bit 0 (`shortCircuit = 1`) iff `nextMin + 2 * epsHwMilli < MARGIN_BIAS`
      so remaining GPU teacher-forcing waves are aborted immediately without loss of soundness. -/
def crossVocabSeqMarginStep
    (hasPrev : Bool) (prevBiasedMin curBiasedMargin epsHwMilli : Nat) : Nat :=
  let nextMin := if hasPrev then min prevBiasedMin curBiasedMargin else curBiasedMargin
  let sc := if nextMin + 2 * epsHwMilli < MARGIN_BIAS then 1 else 0
  nextMin * 2 + sc

/-- Final 4-way cross-vocabulary sequence verdict:
    - `0` = `'reject-drop` (empty or over-cap re-tokenization)
    - `1` = `'mount-zero-gpu` (every token strictly exceeds `+2 * eps_hw`)
    - `2` = `'tie-reanchor-one-wave` (worst-case token lies in honest tie-band `[-2*eps, +2*eps]`)
    - `3` = `'slash-byzantine` (at least one token falls below `-2 * eps_hw`). -/
def crossVocabSeqMarginVerdict
    (tokenCount maxTokensCap biasedMinMargin epsHwMilli : Nat) : Nat :=
  if decide (0 < tokenCount) && decide (tokenCount <= maxTokensCap) then
    let twoEps := 2 * epsHwMilli
    if MARGIN_BIAS + twoEps < biasedMinMargin then
      1
    else if MARGIN_BIAS <= biasedMinMargin + twoEps then
      2
    else
      3
  else
    0

/-- `XVF-2a`: Fail-fast Byzantine short-circuit soundness:
    once `crossVocabSeqMarginStep` asserts bit 0 (`shortCircuit = 1`), EVERY further
    suffix extension `futureMin` preserves `min(nextMin, futureMin) + 2*eps < MARGIN_BIAS`,
    so the full-sequence verdict is mathematically forced to `3` (`slash-byzantine`). -/
theorem cross_vocab_fail_fast_short_circuit_sound
    (hasPrev : Bool) (prevBiasedMin curBiasedMargin futureMargin epsHwMilli : Nat)
    (tokenCount maxTokensCap : Nat)
    (hPos : 0 < tokenCount)
    (hCap : tokenCount <= maxTokensCap)
    (hSc : crossVocabSeqMarginStep hasPrev prevBiasedMin curBiasedMargin epsHwMilli % 2 = 1) :
    let nextMin := crossVocabSeqMarginStep hasPrev prevBiasedMin curBiasedMargin epsHwMilli / 2
    crossVocabSeqMarginVerdict tokenCount maxTokensCap (min nextMin futureMargin) epsHwMilli = 3 := by
  unfold crossVocabSeqMarginStep at hSc ⊢
  dsimp only at hSc ⊢
  have hLt : (if hasPrev = true then min prevBiasedMin curBiasedMargin else curBiasedMargin) +
             2 * epsHwMilli < MARGIN_BIAS := by
    by_cases h : (if hasPrev = true then min prevBiasedMin curBiasedMargin else curBiasedMargin) +
                 2 * epsHwMilli < MARGIN_BIAS
    · exact h
    · simp [h] at hSc
  have hDiv :
      ((if hasPrev = true then min prevBiasedMin curBiasedMargin else curBiasedMargin) * 2 +
        if (if hasPrev = true then min prevBiasedMin curBiasedMargin else curBiasedMargin) +
             2 * epsHwMilli < MARGIN_BIAS then 1 else 0) / 2 =
      (if hasPrev = true then min prevBiasedMin curBiasedMargin else curBiasedMargin) := by
    simp [hLt]; omega
  rw [hDiv]
  have hPosD : decide (0 < tokenCount) = true := decide_eq_true hPos
  have hCapD : decide (tokenCount <= maxTokensCap) = true := decide_eq_true hCap
  have hNotPos : ¬ (MARGIN_BIAS + 2 * epsHwMilli <
                    min (if hasPrev = true then min prevBiasedMin curBiasedMargin else curBiasedMargin) futureMargin) := by
    omega
  have hNotTie : ¬ (MARGIN_BIAS <=
                    min (if hasPrev = true then min prevBiasedMin curBiasedMargin else curBiasedMargin) futureMargin +
                    2 * epsHwMilli) := by
    omega
  unfold crossVocabSeqMarginVerdict
  simp [hPosD, hCapD, hNotPos, hNotTie]

/-- `XVF-2b`: Empty cross-vocabulary re-tokenization (`tokenCount = 0`) is rejected fail-closed (`0`). -/
theorem cross_vocab_empty_retokenization_rejected
    (maxTokensCap biasedMinMargin epsHwMilli : Nat) :
    crossVocabSeqMarginVerdict 0 maxTokensCap biasedMinMargin epsHwMilli = 0 := by
  simp [crossVocabSeqMarginVerdict]

/-- `XVF-2c`: Honest cross-vocabulary FP16/Q4 tie-band is NEVER slashed (`verdict = 2`). -/
theorem cross_vocab_zero_false_kill_on_tie_band
    (tokenCount maxTokensCap biasedMinMargin epsHwMilli : Nat)
    (hPos : 0 < tokenCount)
    (hCap : tokenCount <= maxTokensCap)
    (hLo : MARGIN_BIAS <= biasedMinMargin + 2 * epsHwMilli)
    (hHi : biasedMinMargin <= MARGIN_BIAS + 2 * epsHwMilli) :
    crossVocabSeqMarginVerdict tokenCount maxTokensCap biasedMinMargin epsHwMilli = 2 := by
  unfold crossVocabSeqMarginVerdict
  have hPosD : decide (0 < tokenCount) = true := decide_eq_true hPos
  have hCapD : decide (tokenCount <= maxTokensCap) = true := decide_eq_true hCap
  have hNotPos : ¬ (MARGIN_BIAS + 2 * epsHwMilli < biasedMinMargin) := by omega
  simp [hPosD, hCapD, hNotPos, hLo]

/-! ## `XVF-3`: Dual-Epoch Federated `L0` Morphism Gateway Promotion & Immediate Retraction Law -/

/-- Exact admission predicate for promoting a verified `Bucket-1` federated lemma into
    the live OpenAI `/v1/chat/completions` `(http-plane +l0-morphism-gateway)` TLB. -/
def federatedL0PromotionAdmitted
    (verdictCode : Nat) (promptNonEmpty lemmaNonEmpty : Bool)
    (claimedRisk tauCert cartDredEpoch liveDredEpoch cartPlastEpoch livePlastEpoch : Nat) : Bool :=
  (verdictCode == 1) &&
  promptNonEmpty &&
  lemmaNonEmpty &&
  decide (claimedRisk <= tauCert) &&
  decide (liveDredEpoch <= cartDredEpoch) &&
  decide (livePlastEpoch <= cartPlastEpoch)

/-- `XVF-3a`: Only `mount-zero-gpu` (`verdictCode = 1`) cartridges may enter the live HTTP `L0` TLB;
    `reject-drop (0)`, `tie-reanchor (2)`, and `slash-byzantine (3)` are unconditionally blocked. -/
theorem federated_l0_blocks_non_mounted_verdicts
    (verdictCode : Nat) (promptNonEmpty lemmaNonEmpty : Bool)
    (claimedRisk tauCert cartDredEpoch liveDredEpoch cartPlastEpoch livePlastEpoch : Nat)
    (hNe : verdictCode ≠ 1) :
    federatedL0PromotionAdmitted
      verdictCode promptNonEmpty lemmaNonEmpty
      claimedRisk tauCert cartDredEpoch liveDredEpoch cartPlastEpoch livePlastEpoch = false := by
  unfold federatedL0PromotionAdmitted
  have hBeq : (verdictCode == 1) = false := beq_false_of_ne hNe
  simp [hBeq]

/-- `XVF-3b`: Stale `DRed` or `SI-Plasticity` epoch cartridges are rejected before promotion. -/
theorem federated_l0_blocks_stale_dred_epoch
    (verdictCode : Nat) (promptNonEmpty lemmaNonEmpty : Bool)
    (claimedRisk tauCert cartDredEpoch liveDredEpoch cartPlastEpoch livePlastEpoch : Nat)
    (hStale : cartDredEpoch < liveDredEpoch) :
    federatedL0PromotionAdmitted
      verdictCode promptNonEmpty lemmaNonEmpty
      claimedRisk tauCert cartDredEpoch liveDredEpoch cartPlastEpoch livePlastEpoch = false := by
  unfold federatedL0PromotionAdmitted
  have hFalse : decide (liveDredEpoch <= cartDredEpoch) = false :=
    decide_eq_false (Nat.not_le.mpr hStale)
  simp [hFalse]

/-- `XVF-3c`: Any promoted entry stamped at `(dredEp, plastEp)` is IMMEDIATELY fenced out
    of live `/v1/chat/completions` serving as soon as `fact_updates` increments `dredEp` (`0` stale answers). -/
theorem federated_l0_immediately_fenced_after_dred_retraction
    (detReq noStopOrBan notContam : Bool)
    (dredEp plastEp riskMnats tauCert : Nat) :
    l0MorphismAdmissible
      detReq noStopOrBan notContam
      dredEp (dredEp + 1) plastEp plastEp 0 riskMnats tauCert = false := by
  unfold l0MorphismAdmissible
  have hStale : decide (dredEp + 1 <= dredEp) = false := decide_eq_false (by omega)
  simp [hStale]

/-! ## `XVF-4`: Constructive Adversarial Refutations (`refuteOptimization_disproves`) -/

/-- Witness 1: Naive mean sequence margin aggregation fails to slash a 4-token
    hallucination whose 3 prefix tokens have `+4000` milli margin and whose final token
    is spoofed at `-8000` milli (mean = `+1000 > +30`, but exact worst-case min = `-8000 < -30`). -/
structure SeqMarginSample where
  m0 : Nat
  m1 : Nat
  m2 : Nat
  m3 : Nat
  deriving DecidableEq, Repr

def safeWorstCaseSeqVerdict (s : SeqMarginSample) : Nat :=
  let mn := min (min s.m0 s.m1) (min s.m2 s.m3)
  crossVocabSeqMarginVerdict 4 64 mn 15

def naiveMeanSeqVerdict (s : SeqMarginSample) : Nat :=
  let avg := (s.m0 + s.m1 + s.m2 + s.m3) / 4
  crossVocabSeqMarginVerdict 4 64 avg 15

private def witnessTrailingHallucination : SeqMarginSample :=
  { m0 := MARGIN_BIAS + 4000
    m1 := MARGIN_BIAS + 4000
    m2 := MARGIN_BIAS + 4000
    m3 := MARGIN_BIAS - 8000 }

theorem naive_mean_sequence_margin_refuted :
    ¬ (∀ s : SeqMarginSample,
        decide (naiveMeanSeqVerdict s = safeWorstCaseSeqVerdict s) = true) :=
  refuteOptimization_disproves
    [witnessTrailingHallucination]
    safeWorstCaseSeqVerdict
    naiveMeanSeqVerdict
    (fun _ safe cand => decide (cand = safe))
    witnessTrailingHallucination
    (by decide)

/-- Witness 2: Naive inter-block-only `blk_val` runner-up estimation without checking
    the `<= 15` intra-block siblings overestimates the margin when the true runner-up
    resides inside the same 16-token block `b*` as `t1`, falsely promoting a tie-band token. -/
structure BlockMarginSample where
  top1Val : Nat
  interBlockMax : Nat
  intraBlockSibMax : Nat
  deriving DecidableEq, Repr

def safeBlockMarginVerdict (s : BlockMarginSample) : Nat :=
  let runner := max s.interBlockMax s.intraBlockSibMax
  let bMargin := MARGIN_BIAS + s.top1Val - runner
  crossVocabSeqMarginVerdict 1 64 bMargin 15

def naiveInterBlockOnlyVerdict (s : BlockMarginSample) : Nat :=
  let bMargin := MARGIN_BIAS + s.top1Val - s.interBlockMax
  crossVocabSeqMarginVerdict 1 64 bMargin 15

private def witnessSameBlockRunnerUp : BlockMarginSample :=
  { top1Val := 10000, interBlockMax := 9000, intraBlockSibMax := 9990 }

theorem naive_inter_block_only_margin_refuted :
    ¬ (∀ s : BlockMarginSample,
        decide (naiveInterBlockOnlyVerdict s = safeBlockMarginVerdict s) = true) :=
  refuteOptimization_disproves
    [witnessSameBlockRunnerUp]
    safeBlockMarginVerdict
    naiveInterBlockOnlyVerdict
    (fun _ safe cand => decide (cand = safe))
    witnessSameBlockRunnerUp
    (by decide)

end BeyondTransformerEdvm.CrossVocabTargetedMarginAndFederatedL0Law
