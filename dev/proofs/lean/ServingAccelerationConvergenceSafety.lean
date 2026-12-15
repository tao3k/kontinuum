/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Runtime.ServingAccelerationConvergence
  Feature:   ServingAccelerationConvergenceSafety

  Unbounded universal safety proofs and kernel-verified `BackwardSearch`
  reverse-thinking refutation for:
    1. Quiescent deferred dense weight-arena + megakernel upgrade
       (`deferred-arena-upgrade-admissible?`): NEVER triggers on MoE models,
       NEVER double-packs an attached arena, NEVER stalls an active turn,
       NEVER breaches RAM headroom floor, and ALWAYS admits quiescent dense
       slots with headroom;
    2. Fail-closed cross-model Trace-JIT scope isolation on slot hot-swap
       (`trace-jit-slot-scope-valid?`);
    3. Strict 0-ULP bounded Trace-JIT macro-draft grafting (`trace-jit-graft-budget`)
       and deterministic-only observation (`trace-jit-observe-admissible?`);
    4. Monotonic active acceleration tier-mask encoding (`serving-acceleration-tier-mask`);
    5. Kernel-verified `BackwardSearch` refutation of legacy unupgraded /
       cross-model-leaking / active-turn-packing transitions vs safe exhaustion.
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.ServingAccelerationConvergence

open LeanPoo.Verification

/-! ## 1. Unbounded Mathematical Models of SSOT Policy -/

def deferredArenaUpgradeAdmissible
    (hasMoe arenaAttached allowSyncPack : Bool)
    (activeTurns availRamMb estPackMb floorRamMb : Nat) : Bool :=
  (!hasMoe) &&
  (!arenaAttached) &&
  allowSyncPack &&
  decide (activeTurns = 0) &&
  decide (estPackMb > 0) &&
  decide (availRamMb >= estPackMb + floorRamMb)

def traceJitSlotScopeValid (jitSlot activeSlot jitVocab activeVocab : Nat) : Bool :=
  decide (jitSlot > 0) &&
  decide (jitSlot = activeSlot) &&
  decide (jitVocab > 0) &&
  decide (jitVocab = activeVocab)

def traceJitGraftBudget
    (lossless stoch : Bool)
    (capG curTreeN graftCap macroLen : Nat) : Nat :=
  if (!lossless) || stoch || decide (capG = 0) || decide (macroLen = 0) || decide (curTreeN >= graftCap) then
    0
  else
    min macroLen (min (graftCap - curTreeN) capG)

def traceJitObserveAdmissible (verifiedLen minMacro maxMacro : Nat) (stoch : Bool) : Bool :=
  (!stoch) && decide (verifiedLen >= minMacro) && decide (verifiedLen <= maxMacro)

def servingAccelerationTierMask (ssf mimo q4 pvm jit : Bool) : Nat :=
  (if ssf then 1 else 0) +
  (if mimo then 2 else 0) +
  (if q4 then 4 else 0) +
  (if pvm then 8 else 0) +
  (if jit then 16 else 0)

/-! ## 2. Unbounded Universal Safety Theorems -/

/-- Theorem SAC-1: MoE models NEVER trigger deferred dense arena packing. -/
theorem moe_never_packs_deferred_arena
    (arenaAttached allowSyncPack : Bool)
    (activeTurns availRamMb estPackMb floorRamMb : Nat) :
    deferredArenaUpgradeAdmissible true arenaAttached allowSyncPack activeTurns availRamMb estPackMb floorRamMb = false := by
  simp [deferredArenaUpgradeAdmissible]

/-- Theorem SAC-2: Already-attached arenas NEVER double-pack. -/
theorem attached_arena_never_double_packs
    (hasMoe allowSyncPack : Bool)
    (activeTurns availRamMb estPackMb floorRamMb : Nat) :
    deferredArenaUpgradeAdmissible hasMoe true allowSyncPack activeTurns availRamMb estPackMb floorRamMb = false := by
  simp [deferredArenaUpgradeAdmissible]

/-- Theorem SAC-3: Active serving turns (`activeTurns > 0`) NEVER stall on synchronous arena pack. -/
theorem active_turn_never_packs_arena
    (hasMoe arenaAttached allowSyncPack : Bool)
    (activeTurns availRamMb estPackMb floorRamMb : Nat)
    (hActive : activeTurns > 0) :
    deferredArenaUpgradeAdmissible hasMoe arenaAttached allowSyncPack activeTurns availRamMb estPackMb floorRamMb = false := by
  have hNe : activeTurns ≠ 0 := Nat.ne_of_gt hActive
  simp [deferredArenaUpgradeAdmissible, hNe]

/-- Theorem SAC-4: Quiescent unattached dense slot with verified RAM headroom ALWAYS admits upgrade. -/
theorem quiescent_dense_headroom_admits_upgrade
    (availRamMb estPackMb floorRamMb : Nat)
    (hEst : estPackMb > 0)
    (hRam : availRamMb >= estPackMb + floorRamMb) :
    deferredArenaUpgradeAdmissible false false true 0 availRamMb estPackMb floorRamMb = true := by
  simp [deferredArenaUpgradeAdmissible, hEst, hRam]

/-- Theorem SAC-5: Cross-model slot or vocab mismatch ALWAYS fails closed. -/
theorem cross_model_jit_scope_fail_closed
    (jitSlot activeSlot jitVocab activeVocab : Nat)
    (hMismatch : jitSlot ≠ activeSlot ∨ jitVocab ≠ activeVocab ∨ jitSlot = 0 ∨ jitVocab = 0) :
    traceJitSlotScopeValid jitSlot activeSlot jitVocab activeVocab = false := by
  rcases hMismatch with hS | hV | hZ1 | hZ2
  · simp [traceJitSlotScopeValid, hS]
  · simp [traceJitSlotScopeValid, hV]
  · simp [traceJitSlotScopeValid, hZ1]
  · simp [traceJitSlotScopeValid, hZ2]

/-- Theorem SAC-6: Stochastic sampling (`stoch = true`) NEVER grafts or observes Trace-JIT cartridges. -/
theorem stochastic_turn_never_grafts_or_observes
    (lossless : Bool) (capG curTreeN graftCap macroLen verifiedLen minMacro maxMacro : Nat) :
    traceJitGraftBudget lossless true capG curTreeN graftCap macroLen = 0 ∧
    traceJitObserveAdmissible verifiedLen minMacro maxMacro true = false := by
  simp [traceJitGraftBudget, traceJitObserveAdmissible]

/-- Theorem SAC-7: Admitted Trace-JIT graft count NEVER overflows `graftCap` or `capG` or `macroLen`. -/
theorem trace_jit_graft_budget_bounded
    (lossless stoch : Bool) (capG curTreeN graftCap macroLen : Nat) :
    let b := traceJitGraftBudget lossless stoch capG curTreeN graftCap macroLen
    b ≤ macroLen ∧ b ≤ capG ∧ (b > 0 → curTreeN + b ≤ graftCap) := by
  dsimp only [traceJitGraftBudget]
  split
  · exact ⟨Nat.zero_le _, Nat.zero_le _, fun h => by omega⟩
  · next hNot =>
    have hLt : curTreeN < graftCap := by
      by_cases hGe : curTreeN >= graftCap
      · exfalso
        apply hNot
        simp [hGe]
      · exact Nat.lt_of_not_le hGe
    refine ⟨Nat.min_le_left _ _, Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_right _ _), ?_⟩
    intro _
    have hRem : min macroLen (min (graftCap - curTreeN) capG) ≤ graftCap - curTreeN :=
      Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_left _ _)
    omega

/-- Theorem SAC-8: Upgrading a dense slot from deferred (`q4=false, pvm=false`) to
converged (`q4=true, pvm=true`) strictly increases the acceleration tier mask by 12. -/
theorem arena_upgrade_strictly_increases_tier_mask (ssf mimo jit : Bool) :
    servingAccelerationTierMask ssf mimo true true jit =
    servingAccelerationTierMask ssf mimo false false jit + 12 := by
  cases ssf <;> cases mimo <;> cases jit <;> decide

/-! ## 3. Kernel-Verified `BackwardSearch` Reverse-Thinking Refutation -/

inductive AccelState where
  | idle
  | convergedServing
  | badActiveTurnPackStall
  | badCrossModelJitLeak
  | badStochasticJitMutation
  | badMoEPackFault
  deriving DecidableEq, Repr

inductive AccelAction where
  | legacyPackDuringTurn
  | legacyReuseStaleJit
  | legacyObserveStochastic
  | legacyPackMoE
  | safeQuiescentUpgrade
  | safeSlotSwapResetJit
  | safeDeterministicJitWave
  deriving DecidableEq, Repr

def legacyStepRel : AccelState → AccelAction → AccelState → Prop
  | .idle, .legacyPackDuringTurn,    .badActiveTurnPackStall   => True
  | .idle, .legacyReuseStaleJit,     .badCrossModelJitLeak     => True
  | .idle, .legacyObserveStochastic, .badStochasticJitMutation => True
  | .idle, .legacyPackMoE,           .badMoEPackFault          => True
  | _, _, _ => False

def legacyPredecessors : AccelState → List (AccelAction × AccelState)
  | .badActiveTurnPackStall   => [(.legacyPackDuringTurn, .idle)]
  | .badCrossModelJitLeak     => [(.legacyReuseStaleJit, .idle)]
  | .badStochasticJitMutation => [(.legacyObserveStochastic, .idle)]
  | .badMoEPackFault          => [(.legacyPackMoE, .idle)]
  | _ => []

def legacyBackwardSys : BackwardSystem AccelState AccelAction where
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

def safeStepRel : AccelState → AccelAction → AccelState → Prop
  | .idle, .safeQuiescentUpgrade,     .convergedServing => True
  | .idle, .safeSlotSwapResetJit,     .convergedServing => True
  | .idle, .safeDeterministicJitWave, .convergedServing => True
  | _, _, _ => False

def safePredecessors : AccelState → List (AccelAction × AccelState)
  | .convergedServing => [(.safeQuiescentUpgrade, .idle), (.safeSlotSwapResetJit, .idle), (.safeDeterministicJitWave, .idle)]
  | _ => []

def safeBackwardSys : BackwardSystem AccelState AccelAction where
  isInit := fun s => decide (s = .idle)
  stepRel := safeStepRel
  predecessors := safePredecessors
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [safePredecessors] at hMem
    rcases hMem with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ <;> trivial

/-- Theorem SAC-9 (Reverse-Thinking Refutation): Kernel `backwardSearch`
constructively synthesizes counterexample `AttackTrace`s reaching both
`badCrossModelJitLeak` and `badActiveTurnPackStall` in the legacy system. -/
theorem legacy_serving_refuted_by_backward_search :
    (∃ tr, backwardSearch legacyBackwardSys [.badCrossModelJitLeak] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyBackwardSys [.badActiveTurnPackStall] 4 16 = .refuted tr) := by
  exact ⟨⟨{ initial := .idle, steps := [(.legacyReuseStaleJit, .badCrossModelJitLeak)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacyPackDuringTurn, .badActiveTurnPackStall)] }, rfl⟩⟩

/-- Theorem SAC-10 (Safe Exhaustion): Kernel `backwardSearch` exhausts ALL 4 bad
states under the enforced SSOT safe system with ZERO reachable attacks. -/
theorem safe_serving_exhausts_all_bad_states :
    backwardSearch safeBackwardSys
      [.badActiveTurnPackStall, .badCrossModelJitLeak,
       .badStochasticJitMutation, .badMoEPackFault] 4 16 =
    .exhausted 4 := rfl

/-! ## 4. Machine-Audited Refutation Receipt Binding -/

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract servingAccelerationConvergenceContract
  entry:  servingAccelerationConvergenceEntry
  proves: [moe_never_packs_deferred_arena,
           attached_arena_never_double_packs,
           active_turn_never_packs_arena,
           quiescent_dense_headroom_admits_upgrade,
           cross_model_jit_scope_fail_closed,
           stochastic_turn_never_grafts_or_observes,
           trace_jit_graft_budget_bounded,
           arena_upgrade_strictly_increases_tier_mask,
           legacy_serving_refuted_by_backward_search,
           safe_serving_exhausts_all_bad_states]

end Kontinuum.ServingAccelerationConvergence
