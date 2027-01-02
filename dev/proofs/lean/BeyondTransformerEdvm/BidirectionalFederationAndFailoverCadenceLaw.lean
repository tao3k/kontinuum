import LeanPoo.Verification.AlgorithmicRefutation
import BeyondTransformerEdvm.Bucket3GpuFailoverAndHeterogeneousFederationLaw
import BeyondTransformerEdvm.CrossVocabTargetedMarginAndFederatedL0Law

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Constitution for Bidirectional Cross-Family Template-Whitespace Alignment,
Periodic `Bucket-3` Split-Merkle Cut-Set Cadence, Fail-Closed Bounded UMA Lease
Takeover Backoff, and Live HTTP Federation Boot Preflight
(`dev/proofs/lean/BeyondTransformerEdvm/BidirectionalFederationAndFailoverCadenceLaw.lean`).

Covers four mechanized laws (`BFL-1 .. BFL-4`) plus two constructive refutations
via `LeanPoo.Verification.AlgorithmicRefutation.refuteOptimization_disproves`.
Zero `sorry`, zero custom `axiom`.
-/

namespace BeyondTransformerEdvm.BidirectionalFederationAndFailoverCadenceLaw

open LeanPoo.Verification
open BeyondTransformerEdvm.Bucket3GpuFailoverAndHeterogeneousFederationLaw
open BeyondTransformerEdvm.CrossVocabTargetedMarginAndFederatedL0Law

def TEMPLATE_WS_MAX_PREFIX : Nat := 2
def LEASE_BACKOFF_CAP_LIMIT_MS : Nat := 60000

/-! ## `BFL-1`: Bounded Template-Whitespace Alignment Law -/

/-- Exact pre-lemma alignment selector for bidirectional cross-family verification:
    - `0` = `probe-lemma-now` (enter strict `XVF-2` sequence margin verification immediately)
    - `1` = `advance-template-whitespace` (teacher-force ONE receiver-native pure-whitespace
      formatting token such as Qwen3.5 ChatML `"\n"` before checking canonical UTF-8 `lemma[0]`).
    Strictly bounded to `min(maxPrefixCap, 2)` tokens, requires `top1IsPureWhitespace = true`,
    and requires strict confidence `curBiasedMargin > MARGIN_BIAS + 2 * epsHwMilli`. -/
def templatePrefixAlignAction
    (prefixConsumed maxPrefixCap : Nat)
    (top1MatchesLemma0 top1IsPureWhitespace : Bool)
    (curBiasedMargin epsHwMilli : Nat) : Nat :=
  let effCap := min maxPrefixCap TEMPLATE_WS_MAX_PREFIX
  if decide (prefixConsumed < effCap) &&
     (!top1MatchesLemma0) &&
     top1IsPureWhitespace &&
     decide (MARGIN_BIAS + 2 * epsHwMilli < curBiasedMargin) then
    1
  else
    0

/-- `BFL-1a`: Any non-whitespace/semantic token NEVER triggers prefix skipping (`action = 0`). -/
theorem template_align_never_skips_non_whitespace
    (prefixConsumed maxPrefixCap : Nat)
    (top1MatchesLemma0 : Bool)
    (curBiasedMargin epsHwMilli : Nat) :
    templatePrefixAlignAction
      prefixConsumed maxPrefixCap top1MatchesLemma0 false curBiasedMargin epsHwMilli = 0 := by
  simp [templatePrefixAlignAction]

/-- `BFL-1b`: Alignment strictly terminates once `prefixConsumed >= min(maxPrefixCap, 2)`. -/
theorem template_align_strictly_bounded_by_cap
    (prefixConsumed maxPrefixCap : Nat)
    (top1MatchesLemma0 top1IsPureWhitespace : Bool)
    (curBiasedMargin epsHwMilli : Nat)
    (hBound : TEMPLATE_WS_MAX_PREFIX <= prefixConsumed) :
    templatePrefixAlignAction
      prefixConsumed maxPrefixCap top1MatchesLemma0 top1IsPureWhitespace
      curBiasedMargin epsHwMilli = 0 := by
  unfold templatePrefixAlignAction
  have hNotLt : ¬ (prefixConsumed < min maxPrefixCap TEMPLATE_WS_MAX_PREFIX) := by omega
  have hFalse : decide (prefixConsumed < min maxPrefixCap TEMPLATE_WS_MAX_PREFIX) = false :=
    decide_eq_false hNotLt
  simp [hFalse]

/-- `BFL-1c`: When receiver already matches `lemma[0]`, zero alignment steps are taken. -/
theorem template_align_noop_when_already_matched
    (prefixConsumed maxPrefixCap : Nat)
    (top1IsPureWhitespace : Bool)
    (curBiasedMargin epsHwMilli : Nat) :
    templatePrefixAlignAction
      prefixConsumed maxPrefixCap true top1IsPureWhitespace curBiasedMargin epsHwMilli = 0 := by
  simp [templatePrefixAlignAction]

/-! ## `BFL-2`: Periodic `Bucket-3` Split-Merkle Cut-Set Cadence Law -/

/-- Periodic `Bucket-3` Split-Merkle cut-set emission governor:
    - `0` = `continue-decode` (safe: strictly `tokensSinceCut < cutInterval < tailLimit`)
    - `1` = `emit-cutset` (flush new Ping-Pong Split-Merkle cut-set and reset tail counter)
    - `2` = `reject-invalid-cadence` (fail-closed: `cutInterval = 0` or `cutInterval >= tailLimit`). -/
def bucket3CutsetCadenceAction
    (tokensSinceCut cutInterval tailLimit dirtyBytes maxSlabPayload : Nat) : Nat :=
  if decide (0 < cutInterval) &&
     decide (cutInterval < tailLimit) &&
     decide (tailLimit <= 256) &&
     decide (0 < maxSlabPayload) then
    if decide (cutInterval <= tokensSinceCut) || decide (maxSlabPayload <= dirtyBytes) then
      1
    else
      0
  else
    2

/-- `BFL-2a`: Whenever cadence permits `continue-decode` (`action = 0`), any immediate OS `SIGKILL`
    strictly satisfies `tokensSinceCut < tailLimit`, guaranteeing a non-zero `bucket3FailoverReplayPlan`
    (`0` cold reprefill tokens). -/
theorem bucket3_cadence_guarantees_strict_tail_bound
    (tokensSinceCut cutInterval tailLimit dirtyBytes maxSlabPayload : Nat)
    (cutPos snapDred tombDred : Nat)
    (hCont : bucket3CutsetCadenceAction
               tokensSinceCut cutInterval tailLimit dirtyBytes maxSlabPayload = 0) :
    tokensSinceCut < tailLimit ∧
    0 < bucket3FailoverReplayPlan
          true true true cutPos (cutPos + tokensSinceCut) snapDred tombDred tailLimit := by
  unfold bucket3CutsetCadenceAction at hCont
  by_cases hValid :
      (decide (0 < cutInterval) &&
       decide (cutInterval < tailLimit) &&
       decide (tailLimit <= 256) &&
       decide (0 < maxSlabPayload)) = true
  · simp [hValid] at hCont
    have hCutLt : cutInterval < tailLimit := by
      simp [Bool.and_eq_true] at hValid; exact hValid.1.1.2
    have hLimLe : tailLimit <= 256 := by
      simp [Bool.and_eq_true] at hValid; exact hValid.1.2
    have hTokLt : tokensSinceCut < cutInterval := hCont.1
    have hStrict : tokensSinceCut < tailLimit := by omega
    refine ⟨hStrict, ?_⟩
    unfold bucket3FailoverReplayPlan TAIL_REPLAY_CEIL
    simp [hStrict, hLimLe]; omega
  · simp [hValid] at hCont

/-- `BFL-2b`: Unsafe cadence `cutInterval >= tailLimit` is rejected fail-closed (`2`). -/
theorem bucket3_cadence_rejects_unsafe_interval
    (tokensSinceCut cutInterval tailLimit dirtyBytes maxSlabPayload : Nat)
    (hBad : tailLimit <= cutInterval) :
    bucket3CutsetCadenceAction
      tokensSinceCut cutInterval tailLimit dirtyBytes maxSlabPayload = 2 := by
  unfold bucket3CutsetCadenceAction
  have hFalse : decide (cutInterval < tailLimit) = false := decide_eq_false (by omega)
  simp [hFalse]

/-! ## `BFL-3`: Fail-Closed Bounded UMA Lease Takeover Backoff Law -/

/-- Bounded fail-closed retry backoff controller for post-`SIGKILL` standby takeover
    under `HostUmaCrossProcessGuard.` (NEVER bypasses the guard!):
    - `0` = `fail-closed` (static impossibility, invalid parameters, or retry budget exhausted)
    - `1` = `admitted-now` (no contention; proceed immediately with standby recovery)
    - `2 + 2 * waitMs` = `retry-after-ms` (transient Metal reclaim contention; bounded exponential backoff
      `waitMs = min(capBackoffMs, baseBackoffMs * 2^(min attempt 16)) <= capBackoffMs`). -/
def bucket3TakeoverLeaseRetryAction
    (attempt maxAttempts : Nat)
    (transientContention staticImpossible : Bool)
    (baseBackoffMs capBackoffMs : Nat) : Nat :=
  if staticImpossible ||
     decide (maxAttempts == 0) ||
     decide (baseBackoffMs == 0) ||
     decide (capBackoffMs < baseBackoffMs) ||
     decide (LEASE_BACKOFF_CAP_LIMIT_MS < capBackoffMs) ||
     decide (maxAttempts <= attempt) then
    0
  else if !transientContention then
    1
  else
    let waitMs := min capBackoffMs (baseBackoffMs * (2 ^ (min attempt 16)))
    2 + 2 * waitMs

/-- `BFL-3a`: Static memory impossibility fails closed immediately (`0`, zero spinning). -/
theorem bucket3_lease_retry_immediate_fail_closed_on_static_impossible
    (attempt maxAttempts : Nat) (transientContention : Bool)
    (baseBackoffMs capBackoffMs : Nat) :
    bucket3TakeoverLeaseRetryAction
      attempt maxAttempts transientContention true baseBackoffMs capBackoffMs = 0 := by
  simp [bucket3TakeoverLeaseRetryAction]

/-- `BFL-3b`: Retries strictly terminate once `attempt >= maxAttempts`. -/
theorem bucket3_lease_retry_terminates_at_max_attempts
    (attempt maxAttempts : Nat) (transientContention staticImpossible : Bool)
    (baseBackoffMs capBackoffMs : Nat)
    (hDone : maxAttempts <= attempt) :
    bucket3TakeoverLeaseRetryAction
      attempt maxAttempts transientContention staticImpossible baseBackoffMs capBackoffMs = 0 := by
  unfold bucket3TakeoverLeaseRetryAction
  have hT : decide (maxAttempts <= attempt) = true := decide_eq_true hDone
  simp [hT]

/-- `BFL-3c`: Any scheduled retry wait strictly obeys `(action - 2) / 2 <= capBackoffMs`. -/
theorem bucket3_lease_retry_backoff_bounded_by_cap
    (attempt maxAttempts : Nat) (transientContention staticImpossible : Bool)
    (baseBackoffMs capBackoffMs : Nat)
    (hRetry : 2 <= bucket3TakeoverLeaseRetryAction
                     attempt maxAttempts transientContention staticImpossible
                     baseBackoffMs capBackoffMs) :
    (bucket3TakeoverLeaseRetryAction
      attempt maxAttempts transientContention staticImpossible baseBackoffMs capBackoffMs - 2) / 2
    <= capBackoffMs := by
  have _ := hRetry
  unfold bucket3TakeoverLeaseRetryAction
  split
  · omega
  · split
    · omega
    · dsimp only; omega

/-! ## `BFL-4`: Live HTTP Federation Boot Preflight Law -/

/-- Fail-closed boot admission for declarative live HTTP federation attachment:
    - `0` = `reject-fail-closed` (enabled with unsafe `cutInterval`, `epsHwMilli`, or `leaseMaxRetries`)
    - `1` = `admitted-disabled` (`hasShmPath = false`: zero runtime overhead)
    - `2` = `admitted-enabled` (`hasShmPath = true` with valid cadence, tie-band, and retry bounds). -/
def liveFederationBootAdmitted
    (hasShmPath : Bool)
    (cutInterval tailLimit epsHwMilli leaseMaxRetries : Nat) : Nat :=
  if !hasShmPath then
    1
  else if decide (0 < cutInterval) &&
          decide (cutInterval < tailLimit) &&
          decide (tailLimit <= 16) &&
          decide (0 < epsHwMilli) &&
          decide (epsHwMilli <= 500) &&
          decide (0 < leaseMaxRetries) &&
          decide (leaseMaxRetries <= 16) then
    2
  else
    0

/-- `BFL-4a`: Unconfigured federation (`hasShmPath = false`) always admits cleanly with zero overhead (`1`). -/
theorem live_federation_boot_admits_disabled_zero_overhead
    (cutInterval tailLimit epsHwMilli leaseMaxRetries : Nat) :
    liveFederationBootAdmitted false cutInterval tailLimit epsHwMilli leaseMaxRetries = 1 := by
  simp [liveFederationBootAdmitted]

/-- `BFL-4b`: Enabled federation with `cutInterval >= tailLimit` is rejected fail-closed (`0`). -/
theorem live_federation_boot_rejects_unsafe_cut_interval
    (cutInterval tailLimit epsHwMilli leaseMaxRetries : Nat)
    (hBad : tailLimit <= cutInterval) :
    liveFederationBootAdmitted true cutInterval tailLimit epsHwMilli leaseMaxRetries = 0 := by
  unfold liveFederationBootAdmitted
  have hFalse : decide (cutInterval < tailLimit) = false := decide_eq_false (by omega)
  simp [hFalse]

/-! ## Constructive Adversarial Refutations (`refuteOptimization_disproves`) -/

/-- Witness 1: Naive semantic-prefix skipper ignores `top1IsPureWhitespace` and skips
    a receiver-native negation token (`"not "`), allowing a spoofed lemma `"391"` to bypass
    position-0 verification. `BFL-1` refuses to skip (`0`). -/
structure TemplatePrefixSample where
  prefixConsumed : Nat
  top1IsPureWhitespace : Bool
  curBiasedMargin : Nat
  deriving DecidableEq, Repr

def safeTemplateAlign (s : TemplatePrefixSample) : Nat :=
  templatePrefixAlignAction s.prefixConsumed 2 false s.top1IsPureWhitespace s.curBiasedMargin 15

def naiveSemanticPrefixSkip (s : TemplatePrefixSample) : Nat :=
  if decide (s.prefixConsumed < 2) && decide (MARGIN_BIAS + 30 < s.curBiasedMargin) then 1 else 0

private def witnessNegationPrefix : TemplatePrefixSample :=
  { prefixConsumed := 0, top1IsPureWhitespace := false, curBiasedMargin := MARGIN_BIAS + 5000 }

theorem naive_semantic_prefix_skip_refuted :
    ¬ (∀ s : TemplatePrefixSample,
        decide (naiveSemanticPrefixSkip s = safeTemplateAlign s) = true) :=
  refuteOptimization_disproves
    [witnessNegationPrefix]
    safeTemplateAlign
    naiveSemanticPrefixSkip
    (fun _ safe cand => decide (cand = safe))
    witnessNegationPrefix
    (by decide)

/-- Witness 2: Naive cadence setting `cutInterval = tailLimit = 16` permits `tokensSinceCut = 16`
    on `SIGKILL`, causing `bucket3FailoverReplayPlan` to fail closed (`0`, forced full reprefill)
    instead of bounded tail replay (`< 16`). -/
structure CadenceIntervalSample where
  cutInterval : Nat
  tailLimit : Nat
  tokensSinceCut : Nat
  deriving DecidableEq, Repr

def safeCadenceAccepts (s : CadenceIntervalSample) : Bool :=
  decide (bucket3CutsetCadenceAction s.tokensSinceCut s.cutInterval s.tailLimit 0 8388544 != 2)

def naiveEqualTailCadenceAccepts (s : CadenceIntervalSample) : Bool :=
  decide (0 < s.cutInterval && s.cutInterval <= s.tailLimit)

private def witnessEqualTailLimit : CadenceIntervalSample :=
  { cutInterval := 16, tailLimit := 16, tokensSinceCut := 16 }

theorem naive_equal_tail_interval_refuted :
    ¬ (∀ s : CadenceIntervalSample,
        decide (naiveEqualTailCadenceAccepts s = safeCadenceAccepts s) = true) :=
  refuteOptimization_disproves
    [witnessEqualTailLimit]
    safeCadenceAccepts
    naiveEqualTailCadenceAccepts
    (fun _ safe cand => decide (cand = safe))
    witnessEqualTailLimit
    (by decide)

end BeyondTransformerEdvm.BidirectionalFederationAndFailoverCadenceLaw
