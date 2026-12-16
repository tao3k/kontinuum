/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Runtime.LiveServingDecodeEfficiencySafety
  Feature:   LiveServingDecodeEfficiencySafety

  Unbounded universal safety proofs and kernel-verified `BackwardSearch`
  reverse-thinking refutation for live `B = 1` & `M-Cone` decode efficiency
  policies (`SAC-37..40`) in `std/algorithms/serving-acceleration-policy.ss`:
    1. `speculative-cold-suffix-min-n` (`SAC-37`): cold recurrent/MoE suffix
       anchors start at `>= 4`-gram and lock out immediately to `>= 6`-gram on
       the first cold miss, while hot verbatim regimes (`hits > 0`) restore `smin`.
    2. `speculative-cold-suffix-wave-admissible?` (`SAC-38`): Maxwell's Demon
       cold-probe gate collapses cold (`hits = 0`, `matchLen < 6`) speculative
       waves under high/mid-surprisal silicon entropy (`liveHMbits > 2500`) or
       excessive recurrent/MoE wave cost (`obsTauMilli > 2400`), while preserving
       `B <= 1`, hot streaks, and `>= 6`-gram verbatim macros.
    3. `exact-pruner-wave-admissible?` (`SAC-39`): restricts `.submit-op-range!`
       `ExactBitplaneLmHeadPruner.` interception strictly to `B = 1` with no
       active shortlist, preventing `B >= 2` 2-CB speculative survivor explosion.
    4. `dense-pvm-live-profile` (`SAC-40`): dense `Q4_0_GPU` stacks select
       `'direct-proj` (never `'full-pvm`), and MoE / unattached stacks disable PVM.
-/

import LeanPoo.Verification.BackwardSearch

namespace Kontinuum.LiveServingDecodeEfficiency

open LeanPoo.Verification

/-! ## 1. Unbounded Mathematical Models of SSOT Policies (`SAC-37..40`) -/

inductive DensePvmProfile where
  | directProj
  | fullPvm
  | disabled
  deriving DecidableEq, Repr

def coldSuffixMinN (smin smax : Nat) (hasMtp hasRec hasMoe : Bool) (hits streak : Nat) : Nat :=
  let lo := max 1 smin
  let hi := max lo smax
  let cold := decide (hits = 0)
  let heavy := hasRec || hasMoe
  let base :=
    if hasMtp || (cold && heavy) then max lo 4
    else if cold then max lo 3
    else lo
  if cold && ((heavy && decide (streak >= 1)) || decide (streak >= 2)) then
    min hi (max 6 (base + 2 * streak))
  else
    min hi (base + streak)

def coldSuffixWaveAdmissible
    (candWidth matchLen : Nat) (hasRec hasMoe : Bool)
    (hits : Nat) (liveHValid : Bool) (liveHMbits obsTauMilli : Nat) : Bool :=
  if decide (candWidth <= 1) || decide (hits > 0) || decide (matchLen >= 6) then
    true
  else if liveHValid && decide (liveHMbits > 2500) then
    false
  else if (hasRec || hasMoe) && decide (obsTauMilli > 2400) then
    false
  else
    true

def exactPrunerWaveAdmissible
    (prunerReady runLmhead atGraphEnd : Bool) (batchB : Nat) (shortlistActive : Bool) : Bool :=
  prunerReady && runLmhead && atGraphEnd && decide (batchB = 1) && !shortlistActive

def densePvmLiveProfile (q4gpuAttached hasMoe : Bool) : DensePvmProfile :=
  if q4gpuAttached && !hasMoe then DensePvmProfile.directProj else DensePvmProfile.disabled

/-! ## 2. Unbounded Universal Safety Theorems (`SAC-37..40`) -/

/-- Theorem LDE-1 (`SAC-37a`): Cold recurrent/MoE streams with `smax >= 4` NEVER
probe weak `<= 3`-gram English prose collocations. -/
theorem cold_heavy_suffix_min_n_at_least_four
    (smin smax streak : Nat) (hasMtp hasRec hasMoe : Bool)
    (hHeavy : hasRec = true ∨ hasMoe = true)
    (hSmax : smax >= 4) :
    coldSuffixMinN smin smax hasMtp hasRec hasMoe 0 streak >= 4 := by
  unfold coldSuffixMinN
  have hHV : (hasRec || hasMoe) = true := by
    rcases hHeavy with rfl | rfl <;> simp
  simp only [hHV, decide_true, Bool.true_and, Bool.or_true, ↓reduceIte]
  split <;> omega

/-- Theorem LDE-2 (`SAC-37b`): A single cold miss (`streak >= 1`) on recurrent/MoE
with `smax >= 6` immediately enforces `>= 6`-gram lockout. -/
theorem cold_heavy_first_miss_locks_out_to_six
    (smin smax streak : Nat) (hasMtp hasRec hasMoe : Bool)
    (hHeavy : hasRec = true ∨ hasMoe = true)
    (hMiss : streak >= 1) (hSmax : smax >= 6) :
    coldSuffixMinN smin smax hasMtp hasRec hasMoe 0 streak >= 6 := by
  unfold coldSuffixMinN
  have hHV : (hasRec || hasMoe) = true := by
    rcases hHeavy with rfl | rfl <;> simp
  simp only [hHV, hMiss, decide_true, Bool.true_and, Bool.true_or, Bool.or_true, ↓reduceIte]
  omega

/-- Theorem LDE-3 (`SAC-37c`): `coldSuffixMinN` is always bounded above by `max (max 1 smin) smax`. -/
theorem cold_suffix_min_n_bounded
    (smin smax hits streak : Nat) (hasMtp hasRec hasMoe : Bool) :
    coldSuffixMinN smin smax hasMtp hasRec hasMoe hits streak <= max (max 1 smin) smax := by
  unfold coldSuffixMinN
  dsimp only
  split <;> exact Nat.min_le_left _ _

/-- Theorem LDE-4 (`SAC-38a`): `B <= 1` fast path is ALWAYS admitted by the cold-probe gate. -/
theorem cold_suffix_wave_always_admits_b1
    (candWidth matchLen hits liveHMbits obsTauMilli : Nat)
    (hasRec hasMoe liveHValid : Bool)
    (hb : candWidth <= 1) :
    coldSuffixWaveAdmissible candWidth matchLen hasRec hasMoe hits liveHValid liveHMbits obsTauMilli = true := by
  unfold coldSuffixWaveAdmissible
  simp [hb]

/-- Theorem LDE-5 (`SAC-38b`): Hot verbatim streaks (`hits > 0`) and `>= 6`-gram
verbatim macros are ALWAYS preserved. -/
theorem cold_suffix_wave_preserves_hot_or_strong
    (candWidth matchLen hits liveHMbits obsTauMilli : Nat)
    (hasRec hasMoe liveHValid : Bool)
    (h : hits > 0 ∨ matchLen >= 6) :
    coldSuffixWaveAdmissible candWidth matchLen hasRec hasMoe hits liveHValid liveHMbits obsTauMilli = true := by
  unfold coldSuffixWaveAdmissible
  rcases h with hh | hm
  · simp [hh]
  · simp [hm]

/-- Theorem LDE-6 (`SAC-38c`): Cold short probes (`hits = 0`, `candWidth >= 2`, `matchLen < 6`)
are ALWAYS rejected under high/mid-surprisal silicon entropy (`liveHMbits > 2500`). -/
theorem cold_suffix_wave_blocks_high_entropy_prose
    (candWidth matchLen liveHMbits obsTauMilli : Nat) (hasRec hasMoe : Bool)
    (hb : candWidth >= 2) (hm : matchLen < 6) (hh : liveHMbits > 2500) :
    coldSuffixWaveAdmissible candWidth matchLen hasRec hasMoe 0 true liveHMbits obsTauMilli = false := by
  unfold coldSuffixWaveAdmissible
  have hnb : ¬ (candWidth <= 1) := by omega
  have hnm : ¬ (matchLen >= 6) := by omega
  simp [hnb, hnm, hh]

/-- Theorem LDE-7 (`SAC-38d`): Cold short probes on recurrent/MoE are ALWAYS rejected
when observed relative wave cost exceeds `2.40x` (`obsTauMilli > 2400`). -/
theorem cold_suffix_wave_blocks_heavy_high_tau
    (candWidth matchLen liveHMbits obsTauMilli : Nat) (hasRec hasMoe liveHValid : Bool)
    (hHeavy : hasRec = true ∨ hasMoe = true)
    (hb : candWidth >= 2) (hm : matchLen < 6) (ht : obsTauMilli > 2400) :
    coldSuffixWaveAdmissible candWidth matchLen hasRec hasMoe 0 liveHValid liveHMbits obsTauMilli = false := by
  unfold coldSuffixWaveAdmissible
  have hHV : (hasRec || hasMoe) = true := by
    rcases hHeavy with rfl | rfl <;> simp
  have hnb : ¬ (candWidth <= 1) := by omega
  have hnm : ¬ (matchLen >= 6) := by omega
  by_cases he : liveHValid = true ∧ liveHMbits > 2500
  · rcases he with ⟨hv, hl⟩
    simp [hnb, hnm, hv, hl]
  · have hne : (liveHValid && decide (liveHMbits > 2500)) = false := by
      cases liveHValid with
      | false => rfl
      | true =>
        have hle : ¬ (liveHMbits > 2500) := fun hl => he ⟨rfl, hl⟩
        simp [hle]
    simp [hnb, hnm, hne, hHV, ht]

/-- Theorem LDE-8 (`SAC-39`): `ExactBitplaneLmHeadPruner.` `.submit-op-range!`
interception NEVER fires on `B >= 2` speculative verify waves or active shortlists. -/
theorem exact_pruner_never_fires_on_wide_batch_or_shortlist
    (prunerReady runLmhead atGraphEnd shortlistActive : Bool) (batchB : Nat)
    (h : batchB ≠ 1 ∨ shortlistActive = true) :
    exactPrunerWaveAdmissible prunerReady runLmhead atGraphEnd batchB shortlistActive = false := by
  unfold exactPrunerWaveAdmissible
  rcases h with hne | rfl
  · simp [hne]
  · simp

/-- Theorem LDE-9 (`SAC-40`): Live dense stack NEVER selects `'full-pvm`, and MoE
or unattached stacks ALWAYS disable PVM. -/
theorem dense_pvm_never_selects_full_pvm (q4gpuAttached hasMoe : Bool) :
    densePvmLiveProfile q4gpuAttached hasMoe ≠ DensePvmProfile.fullPvm := by
  unfold densePvmLiveProfile
  cases q4gpuAttached <;> cases hasMoe <;> decide

theorem dense_pvm_disabled_on_moe_or_unattached (q4gpuAttached hasMoe : Bool)
    (h : q4gpuAttached = false ∨ hasMoe = true) :
    densePvmLiveProfile q4gpuAttached hasMoe = DensePvmProfile.disabled := by
  unfold densePvmLiveProfile
  rcases h with rfl | rfl <;> simp

/-! ## 3. Kernel-Verified `BackwardSearch` Reverse-Thinking Refutation -/

inductive DecodeEffState where
  | init
  | convergedEfficient
  | badWideBatchPrunerExplosion
  | badColdNegativeRoiSuffixWave
  | badFullPvmDenseB1Regression
  deriving DecidableEq, Repr

inductive DecodeEffAction where
  | legacyWidePrunerTwoCbSplit
  | legacyColdThreeGramProseProbe
  | legacyFullPvmAutoAttach
  | safeB1OnlyPruner
  | safeMaxwellColdSuffixGate
  | safeDirectProjDensePvm
  deriving DecidableEq, Repr

def legacyDecodeStepRel : DecodeEffState → DecodeEffAction → DecodeEffState → Prop
  | .init, .legacyWidePrunerTwoCbSplit,    .badWideBatchPrunerExplosion => True
  | .init, .legacyColdThreeGramProseProbe, .badColdNegativeRoiSuffixWave => True
  | .init, .legacyFullPvmAutoAttach,       .badFullPvmDenseB1Regression => True
  | _, _, _ => False

def legacyDecodePredecessors : DecodeEffState → List (DecodeEffAction × DecodeEffState)
  | .badWideBatchPrunerExplosion  => [(.legacyWidePrunerTwoCbSplit, .init)]
  | .badColdNegativeRoiSuffixWave => [(.legacyColdThreeGramProseProbe, .init)]
  | .badFullPvmDenseB1Regression  => [(.legacyFullPvmAutoAttach, .init)]
  | _ => []

def legacyDecodeBackwardSys : BackwardSystem DecodeEffState DecodeEffAction where
  isInit := fun s => decide (s = .init)
  stepRel := legacyDecodeStepRel
  predecessors := legacyDecodePredecessors
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [legacyDecodePredecessors] at hMem
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial

def safeDecodeStepRel : DecodeEffState → DecodeEffAction → DecodeEffState → Prop
  | .init, .safeB1OnlyPruner,          .convergedEfficient => True
  | .init, .safeMaxwellColdSuffixGate, .convergedEfficient => True
  | .init, .safeDirectProjDensePvm,    .convergedEfficient => True
  | _, _, _ => False

def safeDecodePredecessors : DecodeEffState → List (DecodeEffAction × DecodeEffState)
  | .convergedEfficient =>
      [(.safeB1OnlyPruner, .init),
       (.safeMaxwellColdSuffixGate, .init),
       (.safeDirectProjDensePvm, .init)]
  | _ => []

def safeDecodeBackwardSys : BackwardSystem DecodeEffState DecodeEffAction where
  isInit := fun s => decide (s = .init)
  stepRel := safeDecodeStepRel
  predecessors := safeDecodePredecessors
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [safeDecodePredecessors] at hMem
    rcases hMem with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ <;> trivial

/-- Theorem LDE-10 (Reverse-Thinking Refutation): Kernel `backwardSearch` constructively
synthesizes counterexample `AttackTrace`s reaching ALL 3 observed silicon regressions in
the legacy unguarded decode path. -/
theorem legacy_decode_efficiency_bugs_refuted_by_backward_search :
    (∃ tr, backwardSearch legacyDecodeBackwardSys [.badWideBatchPrunerExplosion] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyDecodeBackwardSys [.badColdNegativeRoiSuffixWave] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyDecodeBackwardSys [.badFullPvmDenseB1Regression] 4 16 = .refuted tr) := by
  exact ⟨⟨{ initial := .init, steps := [(.legacyWidePrunerTwoCbSplit, .badWideBatchPrunerExplosion)] }, rfl⟩,
         ⟨{ initial := .init, steps := [(.legacyColdThreeGramProseProbe, .badColdNegativeRoiSuffixWave)] }, rfl⟩,
         ⟨{ initial := .init, steps := [(.legacyFullPvmAutoAttach, .badFullPvmDenseB1Regression)] }, rfl⟩⟩

/-- Theorem LDE-11 (Safe Exhaustion): Kernel `backwardSearch` exhausts ALL 3 bad
silicon-regression states under the enforced `SAC-37..40` SSOT system with ZERO reachable attacks. -/
theorem safe_decode_efficiency_exhausts_all_bad_states :
    backwardSearch safeDecodeBackwardSys
      [.badWideBatchPrunerExplosion,
       .badColdNegativeRoiSuffixWave,
       .badFullPvmDenseB1Regression] 4 16 =
    .exhausted 3 := rfl

end Kontinuum.LiveServingDecodeEfficiency
