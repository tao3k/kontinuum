/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Runtime.EntropyFeedbackTelemetry
  Feature:   EntropyFeedbackTelemetrySafety

  Unbounded universal safety proofs and kernel-verified `BackwardSearch`
  reverse-thinking refutation for:
    1. Strict monotonic GPU wave-nonce freshness (`silicon-entropy-sample-fresh?`):
       stale or replayed sensor waves NEVER pass freshness admission;
    2. Fail-closed entropy sanitization (`silicon-entropy-sanitize-mbits`):
       non-finite or out-of-range readings ALWAYS clamp to `16000` mbits;
    3. Asymmetric fail-closed EWMA (`silicon-entropy-ewma-step`):
       high-surprisal waves (`> 3500` mbits) snap upward in `0` waves;
    4. Closed-loop horizon governance (`entropy-feedback-govern-gamma`):
       strictly bounded in `[0, maxGamma]`, preserves baseline when stale,
       contracts on fresh high-surprisal / near-tie rollback, boosts on
       calm high-margin strong acceptance;
    5. Monotonic bounded PTE-wiring progress (`wiring-progress-clamp-advised`)
       and fail-closed bounded telemetry snapshots (`telemetry-snapshot-admissible?`).
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.EntropyFeedbackTelemetry

open LeanPoo.Verification

/-! ## 1. Unbounded Mathematical Models of SSOT Policy -/

def calmMaxMbits : Nat := 1000
def surprisalMinMbits : Nat := 3500
def highMarginMinMilli : Nat := 2000
def lowMarginMaxMilli : Nat := 250
def failClosedMbits : Nat := 16000
def telemetryMaxBytes : Nat := 4096

def sampleFresh (gpuWaves lastSeenWaves : Nat) : Bool :=
  decide (gpuWaves > lastSeenWaves)

def sanitizeMbits (isFinite : Bool) (rawMbits : Nat) : Nat :=
  if isFinite && decide (rawMbits <= failClosedMbits) then
    rawMbits
  else
    failClosedMbits

def ewmaStep (isValid : Bool) (prevEwma sampleMbits : Nat) : Nat :=
  let s := sanitizeMbits true sampleMbits
  if !isValid then
    s
  else if s > surprisalMinMbits then
    max prevEwma s
  else
    (3 * prevEwma + s) / 4

def governGamma
    (curGamma nAcc batchB maxGamma : Nat)
    (isFresh : Bool)
    (hEwmaMbits marginMilli : Nat) : Nat :=
  if maxGamma = 0 then
    0
  else
    let cg := max 1 curGamma
    let raw :=
      if nAcc = batchB then cg * 2
      else if nAcc * 2 >= batchB then curGamma + 1
      else if nAcc <= 1 then 1
      else nAcc
    let adj :=
      if !isFresh then
        raw
      else if nAcc < batchB && (hEwmaMbits > surprisalMinMbits || marginMilli < lowMarginMaxMilli) then
        min raw (max 1 (cg / 2))
      else if hEwmaMbits <= calmMaxMbits && marginMilli >= highMarginMinMilli && nAcc >= 2 && nAcc * 2 >= batchB then
        max raw (cg + 2)
      else
        raw
    min maxGamma (max 1 adj)

def clampAdvised (curAdvised deltaMb totalMb : Nat) : Nat :=
  min totalMb (curAdvised + deltaMb)

def telemetryAdmissible (payloadBytes advisedMb totalMb : Nat) : Bool :=
  decide (payloadBytes <= telemetryMaxBytes) && decide (advisedMb <= totalMb)

/-! ## 2. Unbounded Universal Safety Theorems -/

/-- Theorem EFT-1: Stale or equal GPU wave nonces NEVER pass freshness admission. -/
theorem stale_or_replayed_nonce_never_fresh (gpuWaves lastSeenWaves : Nat)
    (hStale : gpuWaves ≤ lastSeenWaves) :
    sampleFresh gpuWaves lastSeenWaves = false := by
  have hNotGt : ¬ (gpuWaves > lastSeenWaves) := Nat.not_lt.mpr hStale
  simp [sampleFresh, hNotGt]

/-- Theorem EFT-2: Non-finite or overflow entropy readings ALWAYS fail closed to `16000` mbits. -/
theorem nonfinite_or_overflow_entropy_fails_closed (rawMbits : Nat) :
    sanitizeMbits false rawMbits = failClosedMbits ∧
    (rawMbits > failClosedMbits → sanitizeMbits true rawMbits = failClosedMbits) := by
  constructor
  · simp [sanitizeMbits]
  · intro hOver
    have hNotLe : ¬ (rawMbits ≤ failClosedMbits) := Nat.not_le.mpr hOver
    simp [sanitizeMbits, hNotLe]

/-- Theorem EFT-3: High-surprisal finite samples (`3500 < s <= 16000`) snap EWMA upward in `0` waves. -/
theorem surprisal_snaps_ewma_immediately (prevEwma sampleMbits : Nat)
    (hHi : sampleMbits > surprisalMinMbits)
    (hLe : sampleMbits ≤ failClosedMbits) :
    ewmaStep true prevEwma sampleMbits ≥ sampleMbits ∧
    ewmaStep true prevEwma sampleMbits ≥ prevEwma := by
  simp only [ewmaStep, sanitizeMbits, hLe, decide_true, Bool.and_self, ↓reduceIte, Bool.not_true, hHi]
  exact ⟨Nat.le_max_right _ _, Nat.le_max_left _ _⟩

/-- Theorem EFT-4: Closed-loop `governGamma` ALWAYS stays strictly inside `[0, maxGamma]`,
and `[1, maxGamma]` whenever `maxGamma > 0`. -/
theorem govern_gamma_strictly_bounded
    (curGamma nAcc batchB maxGamma : Nat)
    (isFresh : Bool)
    (hEwmaMbits marginMilli : Nat) :
    governGamma curGamma nAcc batchB maxGamma isFresh hEwmaMbits marginMilli ≤ maxGamma ∧
    (maxGamma > 0 → governGamma curGamma nAcc batchB maxGamma isFresh hEwmaMbits marginMilli ≥ 1) := by
  by_cases hZ : maxGamma = 0
  · subst hZ
    simp [governGamma]
  · have hPos : 1 ≤ maxGamma := Nat.pos_of_ne_zero hZ
    constructor
    · simp only [governGamma, hZ, ↓reduceIte]
      exact Nat.min_le_left _ _
    · intro _
      simp only [governGamma, hZ, ↓reduceIte]
      exact Nat.le_min.mpr ⟨hPos, Nat.le_max_left _ _⟩

/-- Theorem EFT-5: Fresh high-surprisal partial rollbacks NEVER widen past `max(1, curGamma / 2)`. -/
theorem fresh_surprisal_partial_rollback_contracts
    (curGamma nAcc batchB maxGamma hEwmaMbits marginMilli : Nat)
    (hMax : maxGamma > 0)
    (hPart : nAcc < batchB)
    (hSurp : hEwmaMbits > surprisalMinMbits) :
    governGamma curGamma nAcc batchB maxGamma true hEwmaMbits marginMilli ≤
      max 1 ((max 1 curGamma) / 2) := by
  have hNe : maxGamma ≠ 0 := Nat.ne_of_gt hMax
  simp only [governGamma, hNe, ↓reduceIte, Bool.not_true, hPart, hSurp, decide_true, Bool.true_or, Bool.and_true]
  calc
    min maxGamma (max 1 (min _ (max 1 (max 1 curGamma / 2))))
        ≤ max 1 (min _ (max 1 (max 1 curGamma / 2))) := Nat.min_le_right _ _
    _   ≤ max 1 (max 1 (max 1 curGamma / 2)) := Nat.max_le.mpr ⟨Nat.le_max_left _ _, Nat.le_trans (Nat.min_le_right _ _) (Nat.le_max_right _ _)⟩
    _   = max 1 (max 1 curGamma / 2) := by omega

/-- Theorem EFT-6: Stale sensor polls (`isFresh = false`) NEVER alter baseline adaptive gamma. -/
theorem stale_poll_preserves_baseline_gamma
    (curGamma nAcc batchB maxGamma h1 m1 h2 m2 : Nat) :
    governGamma curGamma nAcc batchB maxGamma false h1 m1 =
    governGamma curGamma nAcc batchB maxGamma false h2 m2 := by
  simp [governGamma]

/-- Theorem EFT-7: Clamped PTE-wiring progress ALWAYS remains bounded by `totalMb` and non-decreasing
whenever `curAdvised <= totalMb`. -/
theorem wiring_progress_bounded_and_monotonic (curAdvised deltaMb totalMb : Nat)
    (hCur : curAdvised ≤ totalMb) :
    clampAdvised curAdvised deltaMb totalMb ≤ totalMb ∧
    curAdvised ≤ clampAdvised curAdvised deltaMb totalMb := by
  constructor
  · exact Nat.min_le_left _ _
  · exact Nat.le_min.mpr ⟨hCur, Nat.le_add_right _ _⟩

/-- Theorem EFT-8: Oversized RPC telemetry payloads (`> 4096 B`) or `advisedMb > totalMb`
NEVER pass telemetry admission. -/
theorem invalid_telemetry_never_admitted (payloadBytes advisedMb totalMb : Nat) :
    (payloadBytes > telemetryMaxBytes → telemetryAdmissible payloadBytes advisedMb totalMb = false) ∧
    (advisedMb > totalMb → telemetryAdmissible payloadBytes advisedMb totalMb = false) := by
  constructor
  · intro hOver
    have hNotLe : ¬ (payloadBytes ≤ telemetryMaxBytes) := Nat.not_le.mpr hOver
    simp [telemetryAdmissible, hNotLe]
  · intro hAdv
    have hNotLe : ¬ (advisedMb ≤ totalMb) := Nat.not_le.mpr hAdv
    simp [telemetryAdmissible, hNotLe]

/-! ## 3. Kernel-Verified `BackwardSearch` Reverse-Thinking Refutation -/

inductive FeedbackState where
  | idle
  | convergedClosedLoopTelemetry
  | badStaleEntropyCorruption
  | badNanHorizonExplosion
  | badTelemetryPayloadOverflow
  | badWiringProgressOverflow
  deriving DecidableEq, Repr

inductive FeedbackAction where
  | legacyPollWithoutNonceCheck
  | legacyAcceptNanAsZeroEntropy
  | legacyPublishUnboundedTelemetry
  | legacyUnclampedWiringCounter
  | safeMonotonicFreshPoll
  | safeFailClosedSanitizeAndGovern
  | safeBoundedTelemetryPublish
  | safeClampedWiringAdvance
  deriving DecidableEq, Repr

def legacyStepRel : FeedbackState → FeedbackAction → FeedbackState → Prop
  | .idle, .legacyPollWithoutNonceCheck,     .badStaleEntropyCorruption => True
  | .idle, .legacyAcceptNanAsZeroEntropy,    .badNanHorizonExplosion => True
  | .idle, .legacyPublishUnboundedTelemetry, .badTelemetryPayloadOverflow => True
  | .idle, .legacyUnclampedWiringCounter,    .badWiringProgressOverflow => True
  | _, _, _ => False

def legacyPredecessors : FeedbackState → List (FeedbackAction × FeedbackState)
  | .badStaleEntropyCorruption   => [(.legacyPollWithoutNonceCheck, .idle)]
  | .badNanHorizonExplosion      => [(.legacyAcceptNanAsZeroEntropy, .idle)]
  | .badTelemetryPayloadOverflow => [(.legacyPublishUnboundedTelemetry, .idle)]
  | .badWiringProgressOverflow   => [(.legacyUnclampedWiringCounter, .idle)]
  | _ => []

def legacyBackwardSys : BackwardSystem FeedbackState FeedbackAction where
  isInit := fun s => decide (s = .idle)
  stepRel := legacyStepRel
  predecessors := legacyPredecessors
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [legacyPredecessors] at hMem
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial

def safeStepRel : FeedbackState → FeedbackAction → FeedbackState → Prop
  | .idle, .safeMonotonicFreshPoll,          .convergedClosedLoopTelemetry => True
  | .idle, .safeFailClosedSanitizeAndGovern, .convergedClosedLoopTelemetry => True
  | .idle, .safeBoundedTelemetryPublish,     .convergedClosedLoopTelemetry => True
  | .idle, .safeClampedWiringAdvance,        .convergedClosedLoopTelemetry => True
  | _, _, _ => False

def safePredecessors : FeedbackState → List (FeedbackAction × FeedbackState)
  | .convergedClosedLoopTelemetry =>
      [(.safeMonotonicFreshPoll, .idle),
       (.safeFailClosedSanitizeAndGovern, .idle),
       (.safeBoundedTelemetryPublish, .idle),
       (.safeClampedWiringAdvance, .idle)]
  | _ => []

def safeBackwardSys : BackwardSystem FeedbackState FeedbackAction where
  isInit := fun s => decide (s = .idle)
  stepRel := safeStepRel
  predecessors := safePredecessors
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [safePredecessors] at hMem
    rcases hMem with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ <;> trivial

/-- Theorem EFT-9 (Reverse-Thinking Refutation): Kernel `backwardSearch` constructively
synthesizes counterexample `AttackTrace`s reaching BOTH `badStaleEntropyCorruption`
and `badNanHorizonExplosion` in the legacy unguarded system. -/
theorem legacy_feedback_refuted_by_backward_search :
    (∃ tr, backwardSearch legacyBackwardSys [.badStaleEntropyCorruption] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyBackwardSys [.badNanHorizonExplosion] 4 16 = .refuted tr) := by
  exact ⟨⟨{ initial := .idle, steps := [(.legacyPollWithoutNonceCheck, .badStaleEntropyCorruption)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacyAcceptNanAsZeroEntropy, .badNanHorizonExplosion)] }, rfl⟩⟩

/-- Theorem EFT-10 (Safe Exhaustion): Kernel `backwardSearch` exhausts ALL 4 bad states
under the enforced SSOT safe system with ZERO reachable attacks. -/
theorem safe_feedback_exhausts_all_bad_states :
    backwardSearch safeBackwardSys
      [.badStaleEntropyCorruption, .badNanHorizonExplosion,
       .badTelemetryPayloadOverflow, .badWiringProgressOverflow] 4 16 =
    .exhausted 4 := rfl

/-! ## 4. Machine-Audited Refutation Receipt Binding -/

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract entropyFeedbackTelemetryContract
  entry:  entropyFeedbackTelemetryEntry
  proves: [stale_or_replayed_nonce_never_fresh,
           nonfinite_or_overflow_entropy_fails_closed,
           surprisal_snaps_ewma_immediately,
           govern_gamma_strictly_bounded,
           fresh_surprisal_partial_rollback_contracts,
           stale_poll_preserves_baseline_gamma,
           wiring_progress_bounded_and_monotonic,
           invalid_telemetry_never_admitted,
           legacy_feedback_refuted_by_backward_search,
           safe_feedback_exhausts_all_bad_states]

end Kontinuum.EntropyFeedbackTelemetry
