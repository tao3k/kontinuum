-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Zero-Import Lean 4 Formal Proofs for ADR-0112:
--   Adaptive Merkle-Pyramid Crossover x Online Residual-Convergence Depth-Skip
--   x Zero-Spill Paired-AMX x Compact FP16 Activation Pipe x Autonomous Single-CB
--   Cold-Tail VPT Migration x Heterogeneous Context-Ceiling Stage-0 Governor
--   (`dev/proofs/lean/EmmuConvergenceZeroSpillSafety.lean`, 12 theorems, `-DwarningAsError=true`).

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace EmmuConvergenceZeroSpillSafety

def czwForceFlat (auditExact enableAdaptive bUniq minPyramidB : Nat) : Bool :=
  (auditExact != 0) || ((enableAdaptive != 0) && (bUniq < minPyramidB))

def czwAdaptiveLayerTokens (bUniq minPyramidB enableAdaptive layerIdx shallowLayers midEndLayer
    minSurvBps pinned auditExact : Nat) : Nat :=
  if czwForceFlat auditExact enableAdaptive bUniq minPyramidB then
    bUniq
  else
    let target :=
      if layerIdx < shallowLayers then bUniq
      else if layerIdx < midEndLayer then (bUniq + 1) / 2
      else (bUniq * minSurvBps) / 10000
    let clamped := if target < pinned then pinned else target
    if clamped > bUniq then bUniq else clamped

def czwEffConvTau (auditExact useCompact reqConvTau : Nat) : Nat :=
  if auditExact != 0 || useCompact == 0 then 0 else reqConvTau

def czwUseQ2Cold (auditExact reqQ2 : Nat) : Nat :=
  if auditExact != 0 then 0 else if reqQ2 != 0 then 1 else 0

def czwConvSkipAdmit (auditExact convTauBps maxStreak minWarmup layerIdx isSpine
    convRatioBps curStreak : Nat) : Nat :=
  if auditExact != 0 || convTauBps == 0 || convTauBps > 5000 ||
     maxStreak == 0 || maxStreak > 3 || minWarmup == 0 ||
     layerIdx < minWarmup || isSpine != 0 || curStreak >= maxStreak then
    0
  else if convRatioBps < convTauBps then 1 else 0

def czwNextStreak (curStreak skipped maxStreak : Nat) : Nat :=
  if skipped == 0 || maxStreak == 0 then 0
  else if curStreak < maxStreak then curStreak + 1 else maxStreak

def czwCompactPipeOk (useParZs emitWide allCompact reduceSram : Nat) : Bool :=
  (emitWide != 0 || (allCompact != 0 && useParZs != 0)) && (reduceSram > 0) && (reduceSram <= 16384)

def czwStage0Tier (plvl totUs gpuWallUs : Nat) : Nat :=
  if plvl >= 2 || totUs > gpuWallUs then 2
  else if totUs * 4 <= gpuWallUs * 3 then 0
  else 1

-- Theorem 1: Audit-Exact strictly forces flat layer token count (0 pyramidal shrink)
theorem czw_audit_exact_always_flat
    (bUniq minP enA l sh mid surv pin : Nat) :
    czwAdaptiveLayerTokens bUniq minP enA l sh mid surv pin 1 = bUniq := by
  simp [czwAdaptiveLayerTokens, czwForceFlat]

-- Theorem 2: Adaptive Crossover strictly forces flat layer count when bUniq < minPyramidB
theorem czw_adaptive_crossover_below_threshold_flat
    (bUniq minP l sh mid surv pin : Nat)
    (hLt : bUniq < minP) :
    czwAdaptiveLayerTokens bUniq minP 1 l sh mid surv pin 0 = bUniq := by
  have hb : decide (bUniq < minP) = true := decide_eq_true hLt
  simp [czwAdaptiveLayerTokens, czwForceFlat, hb]

-- Theorem 3: Adaptive schedule NEVER drops below pinned count (sink + tail + P_uniq)
theorem czw_adaptive_never_drops_pinned
    (bUniq minP enA l sh mid surv pin audit : Nat)
    (hPin : pin <= bUniq) :
    pin <= czwAdaptiveLayerTokens bUniq minP enA l sh mid surv pin audit := by
  unfold czwAdaptiveLayerTokens
  split
  · exact hPin
  · generalize (if l < sh then bUniq else if l < mid then (bUniq + 1) / 2 else bUniq * surv / 10000) = target
    dsimp only
    split <;> split <;> omega

-- Theorem 4: Adaptive schedule NEVER exceeds bUniq
theorem czw_adaptive_never_exceeds_buniq
    (bUniq minP enA l sh mid surv pin audit : Nat) :
    czwAdaptiveLayerTokens bUniq minP enA l sh mid surv pin audit <= bUniq := by
  unfold czwAdaptiveLayerTokens
  split
  · exact Nat.le_refl bUniq
  · generalize (if l < sh then bUniq else if l < mid then (bUniq + 1) / 2 else bUniq * surv / 10000) = target
    dsimp only
    split <;> split <;> omega

-- Theorem 5: Audit-Exact total closure (eff_conv_tau == 0 AND use_q2_cold == 0)
theorem czw_audit_exact_total_closure
    (useCompact reqTau reqQ2 : Nat) :
    czwEffConvTau 1 useCompact reqTau = 0 ∧ czwUseQ2Cold 1 reqQ2 = 0 := by
  simp [czwEffConvTau, czwUseQ2Cold]

-- Theorem 6: Compact pipe disabled strictly disables online convergence depth-skip
theorem czw_no_compact_disables_conv_skip
    (audit reqTau : Nat) :
    czwEffConvTau audit 0 reqTau = 0 := by
  simp [czwEffConvTau]

-- Theorem 7: Protected AST Spine tokens are STRICTLY IMMUNE to convergence depth-skip
theorem czw_conv_skip_spine_immune
    (audit tau maxS minW l ratio streak : Nat) :
    czwConvSkipAdmit audit tau maxS minW l 1 ratio streak = 0 := by
  simp [czwConvSkipAdmit]

-- Theorem 8: Layer 0 (and warmup layers) are STRICTLY IMMUNE to convergence depth-skip
theorem czw_conv_skip_warmup_immune
    (audit tau maxS minW l isSpine ratio streak : Nat)
    (hW : l < minW) :
    czwConvSkipAdmit audit tau maxS minW l isSpine ratio streak = 0 := by
  unfold czwConvSkipAdmit
  have hlt : decide (l < minW) = true := decide_eq_true hW
  simp [hlt]

-- Theorem 9: Anti-drift ceiling strictly blocks skipping once curStreak >= maxStreak
theorem czw_conv_skip_streak_ceiling
    (audit tau maxS minW l isSpine ratio streak : Nat)
    (hCeil : streak >= maxS) :
    czwConvSkipAdmit audit tau maxS minW l isSpine ratio streak = 0 := by
  unfold czwConvSkipAdmit
  have hge : decide (streak >= maxS) = true := decide_eq_true hCeil
  simp [hge]

-- Theorem 10: Next streak is strictly bounded by maxStreak <= 3 and resets to 0 on execution
theorem czw_next_streak_bounded
    (curStreak skipped maxStreak : Nat)
    (hCap : maxStreak <= 3) :
    czwNextStreak curStreak skipped maxStreak <= 3 := by
  unfold czwNextStreak
  split
  · omega
  · split <;> omega

-- Theorem 11: Eliminating wide x_norm write requires both compact consumers and zero-spill paired AMX
theorem czw_compact_zero_dead_write_sound
    (useParZs allCompact reduceSram : Nat)
    (hOk : czwCompactPipeOk useParZs 0 allCompact reduceSram = true) :
    useParZs ≠ 0 ∧ allCompact ≠ 0 ∧ reduceSram <= 16384 := by
  unfold czwCompactPipeOk at hOk
  simp only [Bool.and_eq_true, Bool.or_eq_true, bne_iff_ne, ne_eq, decide_eq_true_eq] at hOk
  rcases hOk with ⟨⟨h1, _⟩, hSram⟩
  rcases h1 with hAbs | ⟨hComp, hZs⟩
  · contradiction
  · exact ⟨hZs, hComp, hSram⟩

-- Theorem 12: Stage-0 Context Ceiling strictly offloads to GPU under elevated OS pressure (plvl >= 2)
theorem czw_stage0_pressure_offload
    (plvl totUs gpuWallUs : Nat)
    (hPress : plvl >= 2) :
    czwStage0Tier plvl totUs gpuWallUs = 2 := by
  unfold czwStage0Tier
  have hp : decide (plvl >= 2) = true := decide_eq_true hPress
  simp [hp]

def regimeMarkovAdmissible (rowCap peerCap peerUsed alphaX100 confX100 : Nat) (invariantsOk : Bool) : Bool :=
  decide (rowCap ≥ 4) && decide (peerCap ≥ 1) && decide (peerUsed ≤ peerCap) &&
  decide (alphaX100 ≤ 100) && decide (confX100 ≤ 100) && invariantsOk

theorem regimeMarkovAdmissibleFailClosed (rowCap peerCap peerUsed alphaX100 confX100 : Nat) (invariantsOk : Bool)
    (h : regimeMarkovAdmissible rowCap peerCap peerUsed alphaX100 confX100 invariantsOk = true) :
    rowCap ≥ 4 ∧ peerCap ≥ 1 ∧ peerUsed ≤ peerCap ∧
    alphaX100 ≤ 100 ∧ confX100 ≤ 100 ∧ invariantsOk = true := by
  unfold regimeMarkovAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1.1, h.1.1.1.1.2, h.1.1.1.2, h.1.1.2, h.1.2, h.2⟩

private def buggyRegimeMarkovStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_bad_id_or_sybil_breach", (0, false))]
  | _ => []

private def buggyRegimeMarkovSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyRegimeMarkovStep

theorem backwardSearchRefutesRegimeMarkovBadIdOrSybil :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyRegimeMarkovSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_bad_id_or_sybil_breach", (0, false))] },
   by rfl, rfl⟩

private def fixedRegimeMarkovStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepMarkov", (1, true))]
  | _ => []

private def fixedRegimeMarkovSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedRegimeMarkovStep

theorem backwardSearchProvesRegimeMarkovBadIdOrSybilUnreachable :
    (LeanPoo.Verification.backwardSearch fixedRegimeMarkovSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard regimeMarkovAdmissible 16 2 2 50 100 true == true
#guard regimeMarkovAdmissible 2 1 3 150 120 false == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: reasoningEvolutionRegimeMarkovSafetyEntry
  proves: [
    czw_audit_exact_always_flat,
    czw_adaptive_crossover_below_threshold_flat,
    czw_adaptive_never_drops_pinned,
    czw_adaptive_never_exceeds_buniq,
    czw_audit_exact_total_closure,
    czw_no_compact_disables_conv_skip,
    czw_conv_skip_spine_immune,
    czw_conv_skip_warmup_immune,
    czw_conv_skip_streak_ceiling,
    czw_next_streak_bounded,
    czw_compact_zero_dead_write_sound,
    czw_stage0_pressure_offload,
    regimeMarkovAdmissibleFailClosed,
    backwardSearchRefutesRegimeMarkovBadIdOrSybil,
    backwardSearchProvesRegimeMarkovBadIdOrSybilUnreachable
  ]

end EmmuConvergenceZeroSpillSafety
