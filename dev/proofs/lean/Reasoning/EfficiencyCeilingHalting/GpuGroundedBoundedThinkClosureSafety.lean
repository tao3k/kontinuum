-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal Safety Proofs for GPU-Grounded Bounded Thinking Closure, RPC Effort Wire
-- Fidelity, and Origin-Guarded Rare-Atom Diversity Reserve.

namespace Reasoning.EfficiencyCeilingHalting.GpuGroundedBoundedThinkClosureSafety

-- 1. GPU-Grounded Think-Exit Parity (Stage 1 Escalation + Stage 3 Atomic Commit)
structure ActorThinkExitState where
  gpuInThink  : Bool
  hostInThink : Bool
  phantomPush : Bool
  deriving DecidableEq

def gpuGroundedThinkExitStep (s : ActorThinkExitState) (gpuCommittedClose : Bool) : ActorThinkExitState :=
  if gpuCommittedClose then
    { gpuInThink := false, hostInThink := false, phantomPush := false }
  else
    { gpuInThink := s.gpuInThink, hostInThink := s.gpuInThink, phantomPush := false }

theorem gpu_grounded_think_exit_preserves_parity
    (s : ActorThinkExitState) (gpuCommittedClose : Bool) :
    let s' := gpuGroundedThinkExitStep s gpuCommittedClose
    s'.gpuInThink = s'.hostInThink ∧ s'.phantomPush = false := by
  cases gpuCommittedClose <;> simp [gpuGroundedThinkExitStep]

-- 2. RPC Effort Wire Fidelity for Explicit Thinking Budgets
def rpcClampEffortWire (w : Nat) : Nat := Nat.min 16384 w

theorem rpc_effort_wire_preserves_explicit_budget
    (b : Nat) (hb1 : 16 ≤ b) (hb2 : b ≤ 16384) :
    rpcClampEffortWire b = b ∧ rpcClampEffortWire b ≥ 16 := by
  unfold rpcClampEffortWire
  simp only [Nat.min_def]
  split <;> omega

-- 3. Calibrated Explicit Think Budget Grace Window & Answer Headroom
def calibratedThinkEnvelope (maxTokens thinkBudget : Nat) : Bool :=
  decide (thinkBudget ≥ 64 ∧ thinkBudget + 512 ≤ maxTokens)

def answerHeadroom (maxTokens thinkBudget : Nat) : Nat :=
  maxTokens - thinkBudget

theorem calibrated_think_budget_guarantees_headroom
    (maxTokens thinkBudget : Nat)
    (hcal : calibratedThinkEnvelope maxTokens thinkBudget = true) :
    answerHeadroom maxTokens thinkBudget ≥ 512 ∧ thinkBudget ≥ 64 := by
  unfold calibratedThinkEnvelope answerHeadroom at *
  simp only [decide_eq_true_eq] at hcal
  omega

def explicitThinkGrace (b : Nat) : Nat :=
  if b ≥ 96 then Nat.min 128 (b / 4) else 0

def explicitSoftBudget (b : Nat) : Nat :=
  b - explicitThinkGrace b

theorem explicit_budget_grace_window_preserves_clause_margin
    (b : Nat) (hb : b ≥ 96) :
    explicitThinkGrace b ≥ 24 ∧
    explicitThinkGrace b ≤ 128 ∧
    explicitSoftBudget b + explicitThinkGrace b = b ∧
    explicitSoftBudget b ≥ 64 := by
  unfold explicitSoftBudget
  unfold explicitThinkGrace
  simp only [hb, ↓reduceIte, Nat.min_def]
  split <;> omega

-- 4. Origin-Guarded Rare-Atom Diversity Reserve & Bounded Success Tiebreak
def originGuardedRareAdmissible (isComparative sameOrigin : Bool) : Bool :=
  !isComparative && sameOrigin

def rareReserveScore (top1 : Nat) : Nat := (top1 * 82) / 100

theorem origin_guarded_rare_reserve_safe_and_bounded
    (top1 : Nat) (_htop : top1 ≥ 100) :
    originGuardedRareAdmissible true true = false ∧
    originGuardedRareAdmissible false false = false ∧
    originGuardedRareAdmissible false true = true ∧
    rareReserveScore top1 ≤ top1 := by
  unfold originGuardedRareAdmissible rareReserveScore
  refine ⟨rfl, rfl, rfl, ?_⟩
  omega

def rareAtomReserve (directSlots : Nat) (hasRareCand : Bool) : Nat :=
  if directSlots ≥ 4 && hasRareCand then 1 else 0

def primaryDirectSlots (directSlots : Nat) (hasRareCand : Bool) : Nat :=
  directSlots - rareAtomReserve directSlots hasRareCand

theorem rare_atom_reserve_conserves_budget
    (directSlots : Nat) (hasRareCand : Bool) :
    primaryDirectSlots directSlots hasRareCand + rareAtomReserve directSlots hasRareCand = directSlots ∧
    rareAtomReserve directSlots hasRareCand ≤ 1 := by
  unfold primaryDirectSlots rareAtomReserve
  cases hasRareCand <;> by_cases h : directSlots ≥ 4 <;> simp [h] <;> omega

def rareSuccessScore (bs : Nat) (isSuccess : Bool) : Nat :=
  if isSuccess then (bs * 5) / 4 else bs

theorem success_tiebreak_strict_and_bounded
    (bs : Nat) (hbs : bs ≥ 4) :
    rareSuccessScore bs true > rareSuccessScore bs false ∧
    rareSuccessScore bs true * 4 ≤ bs * 5 := by
  unfold rareSuccessScore
  simp
  omega

end Reasoning.EfficiencyCeilingHalting.GpuGroundedBoundedThinkClosureSafety
