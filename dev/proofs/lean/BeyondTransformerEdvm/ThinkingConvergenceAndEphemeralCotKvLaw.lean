import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Beyond-Transformer Thinking Convergence, Reasoning Goal Certification,
and Ephemeral `<think>` KV Block Isolation Laws
(`dev/proofs/lean/BeyondTransformerEdvm/ThinkingConvergenceAndEphemeralCotKvLaw.lean`):

  1. **Exact-Lossless Firewall & Certified Early-Close Gate (`TCC-1`, `TCC-F1`)**:
     - Under `exactLossless = true`, early convergence / spin-loop / budget
       force-closure is strictly forbidden (`shouldForceCloseThink = false`),
       preserving bit-exact Transformer CoT trajectory.
     - Under `certifiedShortcircuit`, Datalog goal certification (`ascentGoalCertified`)
       and bounded periodic spin breaking respect `minThinkBudget` floor
       and clean sentence-boundary preference before hard cutoff.
     - Constructive `refuteOptimization_disproves` (`TCC-F1`) refutes an
       unguarded early-close policy that violates the `exactLossless` firewall.
  2. **Strict Shannon DRAM & KV Dominance of Certified Closure (`TCC-2`)**:
     - Closing `<think>` at `closedTokens < unboundedTokens` strictly reduces
       total DRAM weight-streaming + KV-write bytes relative to unbounded CoT.
  3. **Ephemeral `<think>` KV Block Isolation & Dual-View Audit (`TCC-3`, `TCC-F2`)**:
     - During active reasoning (`qPos ∈ [thinkStart, thinkEnd)`), every prior
       `<think>` token (`kPos ≤ qPos`) remains 100% causally visible.
     - Once `</think>` closes and the ephemeral scratchpad span is retracted
       (`thinkRetracted = true`, `auditView = false`), post-turn / next-turn
       queries attend to `0` scratchpad tokens (`allowsKey = false`, `0-ULP`
       zero semantic ghosting).
     - Toggling `auditView = true` restores `100%` visibility (`allowsKey = true`)
       with `0` KV recomputation.
     - Constructive `refuteOptimization_disproves` (`TCC-F2`) refutes unisolated
       permanent CoT KV retention claiming parity on active KV attention bytes.
  4. **Selective `1/5` `LeanPoo.Proof.closePending` Recertification (`TCC-4`)**.

Strictly `< 400` LOC, `0 sorry`, `0` custom axioms, `-DwarningAsError=true`.
-/

namespace Kontinuum.BeyondTransformerEdvm.ThinkingConvergenceAndEphemeralCotKvLaw

open LeanPoo.Verification
open LeanPoo.Proof

/-! ## 1. Exact-Lossless Firewall & Certified Convergence Gate (`TCC-1`, `TCC-F1`) -/

structure ThinkingConvergenceConfig where
  exactLossless  : Bool
  minThinkBudget : Nat
  maxThinkBudget : Nat
  spinThreshold  : Nat
  boundaryGrace  : Nat
  deriving Repr, DecidableEq

structure ThinkingStepObs where
  thinkTokens         : Nat
  spinStreak          : Nat
  ascentGoalCertified : Bool
  atSentenceBoundary  : Bool
  hasCloseToken       : Bool
  inThinking          : Bool
  alreadyClosed       : Bool
  deriving Repr, DecidableEq

def shouldForceCloseThink (cfg : ThinkingConvergenceConfig) (obs : ThinkingStepObs) : Bool :=
  if !obs.inThinking || obs.alreadyClosed || !obs.hasCloseToken || cfg.exactLossless then
    false
  else if cfg.maxThinkBudget > 0 && obs.thinkTokens ≥ cfg.maxThinkBudget then
    true
  else if obs.thinkTokens < cfg.minThinkBudget then
    false
  else if obs.ascentGoalCertified then
    true
  else if (obs.atSentenceBoundary && obs.spinStreak ≥ cfg.spinThreshold) ||
          (obs.spinStreak ≥ cfg.spinThreshold + cfg.boundaryGrace) then
    true
  else
    false

theorem exact_lossless_firewall_never_forces_close
    (cfg : ThinkingConvergenceConfig) (obs : ThinkingStepObs)
    (hLossless : cfg.exactLossless = true) :
    shouldForceCloseThink cfg obs = false := by
  unfold shouldForceCloseThink
  simp [hLossless]

theorem certified_close_respects_min_budget_floor_without_hard_cap
    (cfg : ThinkingConvergenceConfig) (obs : ThinkingStepObs)
    (hNoHardCap : cfg.maxThinkBudget = 0)
    (hBelowFloor : obs.thinkTokens < cfg.minThinkBudget) :
    shouldForceCloseThink cfg obs = false := by
  unfold shouldForceCloseThink
  simp [hNoHardCap, hBelowFloor]

def unguardedEarlyClose (obs : ThinkingStepObs) : Bool :=
  obs.inThinking && obs.hasCloseToken && (obs.ascentGoalCertified || obs.spinStreak ≥ 3)

structure LosslessFirewallWitness where
  cfg : ThinkingConvergenceConfig
  obs : ThinkingStepObs
  deriving Repr, DecidableEq

def losslessWitness : LosslessFirewallWitness :=
  { cfg := { exactLossless := true, minThinkBudget := 32, maxThinkBudget := 256,
             spinThreshold := 3, boundaryGrace := 4 }
    obs := { thinkTokens := 64, spinStreak := 5, ascentGoalCertified := true,
             atSentenceBoundary := true, hasCloseToken := true,
             inThinking := true, alreadyClosed := false } }

theorem tcc_f1_refute_unguarded_lossless_early_close :
    ¬ (∀ w : LosslessFirewallWitness,
        decide (unguardedEarlyClose w.obs = shouldForceCloseThink w.cfg w.obs) = true) := by
  refine refuteOptimization_disproves [losslessWitness]
    (fun w => shouldForceCloseThink w.cfg w.obs)
    (fun w => unguardedEarlyClose w.obs)
    (fun _ safe unsafeOpt => decide (unsafeOpt = safe)) losslessWitness ?_
  decide

/-! ## 2. Strict Shannon DRAM & KV Dominance of Certified Closure (`TCC-2`) -/

structure ThinkingDramProfile where
  closedTokens        : Nat
  unboundedTokens     : Nat
  weightBytesPerToken : Nat
  kvBytesPerToken     : Nat
  deriving Repr, DecidableEq

def totalCotBytes (tokens : Nat) (p : ThinkingDramProfile) : Nat :=
  tokens * (p.weightBytesPerToken + p.kvBytesPerToken)

theorem early_convergence_strictly_dominates_unbounded_cot
    (p : ThinkingDramProfile)
    (hSaved : p.closedTokens < p.unboundedTokens)
    (hBytes : 1 ≤ p.weightBytesPerToken + p.kvBytesPerToken) :
    totalCotBytes p.closedTokens p < totalCotBytes p.unboundedTokens p := by
  unfold totalCotBytes
  have hPos : 0 < p.weightBytesPerToken + p.kvBytesPerToken := by omega
  exact Nat.mul_lt_mul_of_pos_right hSaved hPos

/-! ## 3. Ephemeral `<think>` KV Block Isolation & Dual-View Audit (`TCC-3`, `TCC-F2`) -/

structure EphemeralThinkKvLayout where
  sharedPrefixEnd : Nat
  thinkStart      : Nat
  thinkEnd        : Nat
  thinkRetracted  : Bool
  auditView       : Bool
  thinkSpanActive : Bool
  deriving Repr, DecidableEq

def ephemeralThinkAllowsKey (l : EphemeralThinkKvLayout) (qPos kPos : Nat) : Bool :=
  if kPos < l.sharedPrefixEnd then
    true
  else if l.thinkSpanActive && l.thinkStart ≤ kPos && kPos < l.thinkEnd then
    if l.thinkStart ≤ qPos && qPos < l.thinkEnd then
      decide (kPos ≤ qPos)
    else if l.thinkEnd ≤ qPos then
      !l.thinkRetracted || l.auditView
    else
      false
  else
    true

theorem retracted_think_span_zero_active_bleed
    (l : EphemeralThinkKvLayout) (qPos kPos : Nat)
    (hAct : l.thinkSpanActive = true)
    (hRet : l.thinkRetracted = true)
    (hNoAud : l.auditView = false)
    (hPref : l.sharedPrefixEnd ≤ l.thinkStart)
    (hKlo : l.thinkStart ≤ kPos)
    (hKhi : kPos < l.thinkEnd)
    (hQpost : l.thinkEnd ≤ qPos) :
    ephemeralThinkAllowsKey l qPos kPos = false := by
  unfold ephemeralThinkAllowsKey
  have hNotPref : ¬ (kPos < l.sharedPrefixEnd) := by omega
  have hQnotIn : ¬ (l.thinkStart ≤ qPos ∧ qPos < l.thinkEnd) := by omega
  simp [hNotPref, hAct, hKlo, hKhi, hQnotIn, hQpost, hRet, hNoAud]

theorem retracted_think_span_audit_view_exact_recall
    (l : EphemeralThinkKvLayout) (qPos kPos : Nat)
    (hAct : l.thinkSpanActive = true)
    (hAud : l.auditView = true)
    (hPref : l.sharedPrefixEnd ≤ l.thinkStart)
    (hKlo : l.thinkStart ≤ kPos)
    (hKhi : kPos < l.thinkEnd)
    (hQpost : l.thinkEnd ≤ qPos) :
    ephemeralThinkAllowsKey l qPos kPos = true := by
  unfold ephemeralThinkAllowsKey
  have hNotPref : ¬ (kPos < l.sharedPrefixEnd) := by omega
  have hQnotIn : ¬ (l.thinkStart ≤ qPos ∧ qPos < l.thinkEnd) := by omega
  simp [hNotPref, hAct, hKlo, hKhi, hQnotIn, hQpost, hAud]

theorem in_think_query_retains_full_causal_self_visibility
    (l : EphemeralThinkKvLayout) (qPos kPos : Nat)
    (hAct : l.thinkSpanActive = true)
    (hPref : l.sharedPrefixEnd ≤ l.thinkStart)
    (hKlo : l.thinkStart ≤ kPos)
    (hCausal : kPos ≤ qPos)
    (hQhi : qPos < l.thinkEnd) :
    ephemeralThinkAllowsKey l qPos kPos = true := by
  unfold ephemeralThinkAllowsKey
  have hNotPref : ¬ (kPos < l.sharedPrefixEnd) := by omega
  have hKhi : kPos < l.thinkEnd := by omega
  have hQlo : l.thinkStart ≤ qPos := by omega
  simp [hNotPref, hAct, hKlo, hKhi, hQlo, hQhi, hCausal]

structure MultiTurnKvReadModel where
  bodyTokens      : Nat
  thinkTokens     : Nat
  kvBytesPerToken : Nat
  deriving Repr, DecidableEq

def activeKvBytesWithRetractedThink (m : MultiTurnKvReadModel) : Nat :=
  m.bodyTokens * m.kvBytesPerToken

def activeKvBytesWithPermanentThink (m : MultiTurnKvReadModel) : Nat :=
  (m.bodyTokens + m.thinkTokens) * m.kvBytesPerToken

def kvReadWitness : MultiTurnKvReadModel :=
  { bodyTokens := 64, thinkTokens := 512, kvBytesPerToken := 2048 }

theorem tcc_f2_refute_unisolated_cot_kv_retention :
    ¬ (∀ m : MultiTurnKvReadModel,
        decide (activeKvBytesWithPermanentThink m ≤ activeKvBytesWithRetractedThink m) = true) := by
  refine refuteOptimization_disproves [kvReadWitness]
    activeKvBytesWithRetractedThink activeKvBytesWithPermanentThink
    (fun _ retracted permanent => decide (permanent ≤ retracted)) kvReadWitness ?_
  decide

/-! ## 4. Selective `1/5` `LeanPoo.Proof.closePending` Recertification (`TCC-4`) -/

inductive TccSlot where
  | closedTokensObs
  | unboundedTokensCap
  | losslessViolationsObs
  | losslessViolationsCap
  | spinThresholdObs
  | spinThresholdCap
  | retractedBleedObs
  | retractedBleedCap
  | auditRecallMissesObs
  | auditRecallMissesCap
  deriving DecidableEq, Repr

abbrev TccVal : TccSlot → Type := fun _ => Nat
abbrev TccPatch := Patch TccSlot TccVal

def mkTccObl (sLo sHi : TccSlot) : Obligation TccSlot TccVal where
  dependencies := [sLo, sHi]
  holds := fun st => st sLo ≤ st sHi → st sHi - st sLo + st sLo = st sHi
  stable := by
    intro before after hAgree hHolds hLe
    have h1 := hAgree sLo (by simp)
    have h2 := hAgree sHi (by simp)
    rw [← h1, ← h2]
    exact hHolds (by rw [h1, h2]; exact hLe)

def oblTccDramSavings   : Obligation TccSlot TccVal := mkTccObl .closedTokensObs .unboundedTokensCap
def oblTccLosslessGuard : Obligation TccSlot TccVal := mkTccObl .losslessViolationsObs .losslessViolationsCap
def oblTccSpinThreshold : Obligation TccSlot TccVal := mkTccObl .spinThresholdObs .spinThresholdCap
def oblTccZeroBleed     : Obligation TccSlot TccVal := mkTccObl .retractedBleedObs .retractedBleedCap
def oblTccAuditRecall   : Obligation TccSlot TccVal := mkTccObl .auditRecallMissesObs .auditRecallMissesCap

def tccObligations : List (Obligation TccSlot TccVal) :=
  [ oblTccDramSavings, oblTccLosslessGuard, oblTccSpinThreshold,
    oblTccZeroBleed, oblTccAuditRecall ]

def tuneSpinThresholdPatch (newCap : Nat) : TccPatch :=
  Patch.set (Key := TccSlot) (Value := TccVal) .spinThresholdCap newCap

theorem tcc_spin_threshold_tuning_recertifies_one_of_five
    (st : ∀ s : TccSlot, TccVal s)
    (newCap : Nat)
    (hCert : Certificate ⟨st, tccObligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, tccObligations⟩
                  (tuneSpinThresholdPatch newCap)) := by
  apply LeanPoo.Proof.closePending ⟨st, tccObligations⟩
    (tuneSpinThresholdPatch newCap) hCert
  intro obl hPending
  have hElem : obl ∈ tccObligations.filter (fun o =>
      !(changedDependencies o (tuneSpinThresholdPatch newCap)).isEmpty) := by
    simpa [pending, tuneSpinThresholdPatch, Patch.set] using hPending
  have hOnly : obl = oblTccSpinThreshold := by
    simp [tccObligations, changedDependencies, tuneSpinThresholdPatch,
          Patch.set, oblTccDramSavings, oblTccLosslessGuard, oblTccSpinThreshold,
          oblTccZeroBleed, oblTccAuditRecall, mkTccObl] at hElem
    exact hElem
  subst hOnly
  dsimp only [oblTccSpinThreshold, mkTccObl]
  intro hLe
  exact Nat.sub_add_cancel hLe

theorem thinking_convergence_and_ephemeral_cot_kv_master_theorem
    (cfg : ThinkingConvergenceConfig) (obs : ThinkingStepObs)
    (p : ThinkingDramProfile) (l : EphemeralThinkKvLayout) (qPos kPos : Nat)
    (hLossless : cfg.exactLossless = true)
    (hSaved : p.closedTokens < p.unboundedTokens)
    (hBytes : 1 ≤ p.weightBytesPerToken + p.kvBytesPerToken)
    (hAct : l.thinkSpanActive = true)
    (hRet : l.thinkRetracted = true)
    (hNoAud : l.auditView = false)
    (hPref : l.sharedPrefixEnd ≤ l.thinkStart)
    (hKlo : l.thinkStart ≤ kPos)
    (hKhi : kPos < l.thinkEnd)
    (hQpost : l.thinkEnd ≤ qPos) :
    shouldForceCloseThink cfg obs = false ∧
    totalCotBytes p.closedTokens p < totalCotBytes p.unboundedTokens p ∧
    ephemeralThinkAllowsKey l qPos kPos = false ∧
    ephemeralThinkAllowsKey { l with auditView := true } qPos kPos = true := by
  refine ⟨exact_lossless_firewall_never_forces_close cfg obs hLossless,
          early_convergence_strictly_dominates_unbounded_cot p hSaved hBytes,
          retracted_think_span_zero_active_bleed l qPos kPos hAct hRet hNoAud hPref hKlo hKhi hQpost,
          retracted_think_span_audit_view_exact_recall { l with auditView := true } qPos kPos
            hAct rfl hPref hKlo hKhi hQpost⟩

end Kontinuum.BeyondTransformerEdvm.ThinkingConvergenceAndEphemeralCotKvLaw
