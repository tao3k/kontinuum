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

def naturalForkTurnAdmissible
    (stoch thinkMode b1Only : Bool)
    (promptLen maxToks kvPos maxSeq : Nat) : Bool :=
  (!stoch) &&
  (!thinkMode) &&
  (!b1Only) &&
  decide (promptLen > 0) &&
  decide (maxToks >= 64) &&
  decide (kvPos + maxToks < maxSeq)

def naturalForkHoleTokenBudget (remToks effLanes kvHeadroom : Nat) : Nat :=
  if decide (remToks = 0) || decide (effLanes < 2) || decide (kvHeadroom = 0) then
    0
  else
    let perRem := remToks / effLanes
    let perKv  := (kvHeadroom / effLanes) - 24
    let capped := min 64 (min perRem perKv)
    if decide (capped >= 16) then capped else 0

def lightweightAccelFloorRamMb (heavyFloorRamMb : Nat) : Nat :=
  min heavyFloorRamMb 2048

def naturalForkCorouterAdmissible
    (hasMoe corouterLive stoch slcCleared : Bool) (effLanes : Nat) : Bool :=
  hasMoe &&
  corouterLive &&
  (!stoch) &&
  slcCleared &&
  decide (effLanes >= 3) &&
  decide (effLanes <= 16)

def naturalForkStreamCursorStep (curIdx nLanes : Nat) (curDone : Bool) : Nat × Bool × Bool :=
  if decide (curIdx >= nLanes) then
    (nLanes, false, false)
  else if curDone then
    (curIdx + 1, false, true)
  else
    (curIdx, true, false)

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

/-- Theorem SAC-11: Stochastic, thinking, or `b1-baseline` turns ALWAYS fail closed for natural-fork M-Cone. -/
theorem natural_fork_non_det_or_think_fail_closed
    (stoch thinkMode b1Only : Bool) (promptLen maxToks kvPos maxSeq : Nat)
    (hBlock : stoch = true ∨ thinkMode = true ∨ b1Only = true) :
    naturalForkTurnAdmissible stoch thinkMode b1Only promptLen maxToks kvPos maxSeq = false := by
  rcases hBlock with rfl | rfl | rfl <;> simp [naturalForkTurnAdmissible]

/-- Theorem SAC-12: KV overflow, empty prompt, or sub-64 token budget ALWAYS fails closed. -/
theorem natural_fork_kv_or_budget_fail_closed
    (stoch thinkMode b1Only : Bool) (promptLen maxToks kvPos maxSeq : Nat)
    (hBlock : promptLen = 0 ∨ maxToks < 64 ∨ kvPos + maxToks >= maxSeq) :
    naturalForkTurnAdmissible stoch thinkMode b1Only promptLen maxToks kvPos maxSeq = false := by
  rcases hBlock with rfl | hTok | hKv
  · simp [naturalForkTurnAdmissible]
  · have hNot : ¬ (maxToks >= 64) := by omega
    simp [naturalForkTurnAdmissible, hNot]
  · have hNot : ¬ (kvPos + maxToks < maxSeq) := by omega
    simp [naturalForkTurnAdmissible, hNot]

/-- Theorem SAC-13: Admitted natural-fork per-hole token budget is strictly bounded by `[16..64]`
and never exceeds remaining response budget or reserved KV lane headroom. -/
theorem natural_fork_hole_budget_bounded (remToks effLanes kvHeadroom : Nat) :
    let b := naturalForkHoleTokenBudget remToks effLanes kvHeadroom
    b ≤ 64 ∧
    (effLanes < 2 → b = 0) ∧
    (b > 0 → 16 ≤ b ∧ b * effLanes ≤ remToks ∧ (b + 24) * effLanes ≤ kvHeadroom) := by
  dsimp only [naturalForkHoleTokenBudget]
  split
  · next hCond =>
    refine ⟨Nat.zero_le _, fun _ => rfl, fun h => by omega⟩
  · next hNot =>
    have hLanes : effLanes ≥ 2 := by
      by_cases hLt : effLanes < 2
      · exfalso; apply hNot; simp [hLt]
      · omega
    split
    · next hGe16 =>
      have hCap64 : min 64 (min (remToks / effLanes) (kvHeadroom / effLanes - 24)) ≤ 64 :=
        Nat.min_le_left _ _
      have hCapRem : min 64 (min (remToks / effLanes) (kvHeadroom / effLanes - 24)) ≤ remToks / effLanes :=
        Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_left _ _)
      have hCapKv : min 64 (min (remToks / effLanes) (kvHeadroom / effLanes - 24)) ≤ kvHeadroom / effLanes - 24 :=
        Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_right _ _)
      have hGe16' : 16 ≤ min 64 (min (remToks / effLanes) (kvHeadroom / effLanes - 24)) :=
        of_decide_eq_true hGe16
      have hMulRem : min 64 (min (remToks / effLanes) (kvHeadroom / effLanes - 24)) * effLanes ≤ remToks := by
        calc min 64 (min (remToks / effLanes) (kvHeadroom / effLanes - 24)) * effLanes
            ≤ (remToks / effLanes) * effLanes := Nat.mul_le_mul_right effLanes hCapRem
          _ ≤ remToks := Nat.div_mul_le_self remToks effLanes
      have hKvAdd : min 64 (min (remToks / effLanes) (kvHeadroom / effLanes - 24)) + 24 ≤ kvHeadroom / effLanes := by
        omega
      have hMulKv : (min 64 (min (remToks / effLanes) (kvHeadroom / effLanes - 24)) + 24) * effLanes ≤ kvHeadroom := by
        calc (min 64 (min (remToks / effLanes) (kvHeadroom / effLanes - 24)) + 24) * effLanes
            ≤ (kvHeadroom / effLanes) * effLanes := Nat.mul_le_mul_right effLanes hKvAdd
          _ ≤ kvHeadroom := Nat.div_mul_le_self kvHeadroom effLanes
      exact ⟨hCap64, fun hLt => by omega, fun _ => ⟨hGe16', hMulRem, hMulKv⟩⟩
    · refine ⟨Nat.zero_le _, fun _ => rfl, fun h => by omega⟩

/-- Theorem SAC-14: Lightweight GPU accelerator RAM floor is always bounded in
`[0, min(heavy, 2048)]` and decouples `<= 64 MiB` accelerators from the heavy
`8192 MiB` dense arena floor. -/
theorem lightweight_accel_floor_bounded_and_decoupled (heavy : Nat) :
    lightweightAccelFloorRamMb heavy ≤ 2048 ∧
    lightweightAccelFloorRamMb heavy ≤ heavy ∧
    (heavy ≥ 2048 → lightweightAccelFloorRamMb heavy = 2048) := by
  unfold lightweightAccelFloorRamMb
  refine ⟨Nat.min_le_right _ _, Nat.min_le_left _ _, ?_⟩
  intro hGe
  exact Nat.min_eq_right hGe

/-- Theorem SAC-15: Temporary `ArgmaxInvariantCert.` co-router promotion during
`M-Cone` ALWAYS fails closed on dense models, missing co-router, stochastic turns,
uncleared 2-wave SLC ring, or out-of-range lane widths (`< 3` or `> 16`). -/
theorem natural_fork_corouter_fail_closed
    (hasMoe corouterLive stoch slcCleared : Bool) (effLanes : Nat)
    (hBlock : hasMoe = false ∨ corouterLive = false ∨ stoch = true ∨
              slcCleared = false ∨ effLanes < 3 ∨ effLanes > 16) :
    naturalForkCorouterAdmissible hasMoe corouterLive stoch slcCleared effLanes = false := by
  unfold naturalForkCorouterAdmissible
  rcases hBlock with rfl | rfl | rfl | rfl | hLt | hGt
  · simp
  · simp
  · simp
  · simp
  · have hNot : ¬ (effLanes >= 3) := by omega
    simp [hNot]
  · have hNot : ¬ (effLanes <= 16) := by omega
    simp [hNot]

/-- Theorem SAC-16: Progressive in-order lane streaming cursor is strictly
monotonic, bounded by `nLanes`, mutually exclusive between live-emit and
advance, advances by at most 1 per completion (zero skipped/reordered lanes),
and saturates cleanly at `nLanes`. -/
theorem natural_fork_stream_cursor_monotonic_and_in_order
    (curIdx nLanes : Nat) (curDone : Bool) :
    let (nextIdx, emitLive, advance) := naturalForkStreamCursorStep curIdx nLanes curDone
    nextIdx ≤ nLanes ∧
    ¬ (emitLive = true ∧ advance = true) ∧
    (curIdx < nLanes → curIdx ≤ nextIdx ∧ nextIdx ≤ curIdx + 1) ∧
    (advance = true → curIdx < nLanes ∧ nextIdx = curIdx + 1 ∧ curDone = true) ∧
    (curIdx ≥ nLanes → nextIdx = nLanes ∧ emitLive = false ∧ advance = false) := by
  unfold naturalForkStreamCursorStep
  by_cases hGe : curIdx >= nLanes
  · simp [hGe]
    omega
  · cases curDone
    · simp [hGe]
      omega
    · simp [hGe]
      omega

/-! ## 3. Kernel-Verified `BackwardSearch` Reverse-Thinking Refutation -/

inductive AccelState where
  | idle
  | convergedServing
  | badActiveTurnPackStall
  | badCrossModelJitLeak
  | badStochasticJitMutation
  | badMoEPackFault
  | badUnclearedSlcCoroute
  | badOutOfOrderLaneEmit
  deriving DecidableEq, Repr

inductive AccelAction where
  | legacyPackDuringTurn
  | legacyReuseStaleJit
  | legacyObserveStochastic
  | legacyPackMoE
  | legacyCorouteWithoutSlcClear
  | legacySkipUnfinishedLane
  | safeQuiescentUpgrade
  | safeSlotSwapResetJit
  | safeDeterministicJitWave
  | safeClearedSlcCoroute
  | safeInOrderCursorAdvance
  deriving DecidableEq, Repr

def legacyStepRel : AccelState → AccelAction → AccelState → Prop
  | .idle, .legacyPackDuringTurn,         .badActiveTurnPackStall   => True
  | .idle, .legacyReuseStaleJit,          .badCrossModelJitLeak     => True
  | .idle, .legacyObserveStochastic,      .badStochasticJitMutation => True
  | .idle, .legacyPackMoE,                .badMoEPackFault          => True
  | .idle, .legacyCorouteWithoutSlcClear, .badUnclearedSlcCoroute   => True
  | .idle, .legacySkipUnfinishedLane,     .badOutOfOrderLaneEmit    => True
  | _, _, _ => False

def legacyPredecessors : AccelState → List (AccelAction × AccelState)
  | .badActiveTurnPackStall   => [(.legacyPackDuringTurn, .idle)]
  | .badCrossModelJitLeak     => [(.legacyReuseStaleJit, .idle)]
  | .badStochasticJitMutation => [(.legacyObserveStochastic, .idle)]
  | .badMoEPackFault          => [(.legacyPackMoE, .idle)]
  | .badUnclearedSlcCoroute   => [(.legacyCorouteWithoutSlcClear, .idle)]
  | .badOutOfOrderLaneEmit    => [(.legacySkipUnfinishedLane, .idle)]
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
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial

def safeStepRel : AccelState → AccelAction → AccelState → Prop
  | .idle, .safeQuiescentUpgrade,     .convergedServing => True
  | .idle, .safeSlotSwapResetJit,     .convergedServing => True
  | .idle, .safeDeterministicJitWave, .convergedServing => True
  | .idle, .safeClearedSlcCoroute,    .convergedServing => True
  | .idle, .safeInOrderCursorAdvance, .convergedServing => True
  | _, _, _ => False

def safePredecessors : AccelState → List (AccelAction × AccelState)
  | .convergedServing =>
      [(.safeQuiescentUpgrade, .idle), (.safeSlotSwapResetJit, .idle),
       (.safeDeterministicJitWave, .idle), (.safeClearedSlcCoroute, .idle),
       (.safeInOrderCursorAdvance, .idle)]
  | _ => []

def safeBackwardSys : BackwardSystem AccelState AccelAction where
  isInit := fun s => decide (s = .idle)
  stepRel := safeStepRel
  predecessors := safePredecessors
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [safePredecessors] at hMem
    rcases hMem with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ <;> trivial

/-- Theorem SAC-9 (Reverse-Thinking Refutation): Kernel `backwardSearch`
constructively synthesizes counterexample `AttackTrace`s reaching legacy
cross-model leak, active-turn stall, uncleared SLC co-routing, and out-of-order emit. -/
theorem legacy_serving_refuted_by_backward_search :
    (∃ tr, backwardSearch legacyBackwardSys [.badCrossModelJitLeak] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyBackwardSys [.badActiveTurnPackStall] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyBackwardSys [.badUnclearedSlcCoroute] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyBackwardSys [.badOutOfOrderLaneEmit] 4 16 = .refuted tr) := by
  exact ⟨⟨{ initial := .idle, steps := [(.legacyReuseStaleJit, .badCrossModelJitLeak)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacyPackDuringTurn, .badActiveTurnPackStall)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacyCorouteWithoutSlcClear, .badUnclearedSlcCoroute)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacySkipUnfinishedLane, .badOutOfOrderLaneEmit)] }, rfl⟩⟩

/-- Theorem SAC-10 (Safe Exhaustion): Kernel `backwardSearch` exhausts ALL 6 bad
states under the enforced SSOT safe system with ZERO reachable attacks. -/
theorem safe_serving_exhausts_all_bad_states :
    backwardSearch safeBackwardSys
      [.badActiveTurnPackStall, .badCrossModelJitLeak,
       .badStochasticJitMutation, .badMoEPackFault,
       .badUnclearedSlcCoroute, .badOutOfOrderLaneEmit] 4 16 =
    .exhausted 6 := rfl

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
           safe_serving_exhausts_all_bad_states,
           natural_fork_non_det_or_think_fail_closed,
           natural_fork_kv_or_budget_fail_closed,
           natural_fork_hole_budget_bounded,
           lightweight_accel_floor_bounded_and_decoupled,
           natural_fork_corouter_fail_closed,
           natural_fork_stream_cursor_monotonic_and_in_order]

end Kontinuum.ServingAccelerationConvergence
