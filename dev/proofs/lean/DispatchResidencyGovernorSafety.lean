/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Formal Proofs for Zero-Legacy Residency-Adaptive Dispatch,
  Checkpoint-Replay, Tier-3 NVMe Hydration, Multi-Choice Fanout,
  Context-Shield TTL/Pin & Bounded Tape-Cache Governance
  (`REQ-DELC-50`, `RT-153..RT-159`).

  Strictly owns UNBOUNDED algebraic, order-theoretic, C4-linearization, and
  arbitrary-list patch-composition properties directly on `tao3k/lean-poo`.
  Bounded concurrent runtime interleavings are verified orthogonally in
  `dev/proofs/quint/dispatch_residency_governor_spec.qnt`.
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.DispatchResidencyZeroLegacySafety

open LeanPoo.C4
open LeanPoo.Proof

-- ============================================================================
-- 1. C4 Linearization of DispatchResidencyPolicy. < DispatchResidencyBase.
-- ============================================================================

def dispatchResidencyC4Graph : Graph :=
  ⟨[
    ⟨"DispatchResidencyPolicy", [["DispatchResidencyBase"]], false⟩,
    ⟨"DispatchResidencyBase",   [],                          true⟩
  ]⟩

theorem c4_dispatch_residency_policy_verified :
    (linearizeVerified dispatchResidencyC4Graph "DispatchResidencyPolicy").toOption.map (·.output)
      = some ["DispatchResidencyPolicy", "DispatchResidencyBase"] := by
  native_decide

theorem c4_dispatch_residency_policy_head_strict :
    ((linearizeVerified dispatchResidencyC4Graph "DispatchResidencyPolicy").toOption.bind
      (fun vo => vo.output.head?)) = some "DispatchResidencyPolicy" := by
  native_decide

-- ============================================================================
-- 2. Unbounded 5-Mode Dispatch-Residency Precedence Algebra (RT-159)
-- ============================================================================

inductive DispatchResidencyMode where
  | zeroGpuBypass
  | failClosedDeny
  | conservativeReplay
  | pressureContracted
  | adaptiveRoofline
  deriving DecidableEq, Repr

def classifyDispatchResidencyMode
    (zeroGpuBypass gpuAdmit : Bool)
    (pressureLevel : Nat) : DispatchResidencyMode :=
  if zeroGpuBypass then .zeroGpuBypass
  else if !gpuAdmit || pressureLevel ≥ 3 then .failClosedDeny
  else if pressureLevel = 2 then .conservativeReplay
  else if pressureLevel = 1 then .pressureContracted
  else .adaptiveRoofline

theorem zero_gpu_bypass_highest_priority
    (gpuAdmit : Bool) (pressureLevel : Nat) :
    classifyDispatchResidencyMode true gpuAdmit pressureLevel = .zeroGpuBypass := by
  rfl

theorem fail_closed_when_denied_or_critical
    (gpuAdmit : Bool) (pressureLevel : Nat)
    (h : gpuAdmit = false ∨ pressureLevel ≥ 3) :
    classifyDispatchResidencyMode false gpuAdmit pressureLevel = .failClosedDeny := by
  unfold classifyDispatchResidencyMode
  rcases h with hdeny | hcrit
  · simp [hdeny]
  · have hge : decide (pressureLevel ≥ 3) = true := decide_eq_true hcrit
    simp [hge]

-- ============================================================================
-- 3. Unbounded Checkpoint-Replay & Tier-3 Disk Hydration Safety (RT-153, RT-154)
-- ============================================================================

def replayAdmissible (admit : Bool) (pressureLevel : Nat) (memGovOk : Bool) : Bool :=
  admit && memGovOk && decide (pressureLevel < 3)

theorem replay_denied_when_breaker_critical_or_mem_denied
    (admit memGovOk : Bool) (pressureLevel : Nat)
    (h : admit = false ∨ memGovOk = false ∨ pressureLevel ≥ 3) :
    replayAdmissible admit pressureLevel memGovOk = false := by
  unfold replayAdmissible
  rcases h with h1 | h2 | h3
  · simp [h1]
  · simp [h2]
  · have hlt : decide (pressureLevel < 3) = false := decide_eq_false (by omega)
    simp [hlt]

def diskHydrateAdmissible (admit : Bool) (pressureLevel : Nat) : Bool :=
  admit && decide (pressureLevel < 2)

theorem disk_hydrate_denied_under_high_pressure
    (admit : Bool) (pressureLevel : Nat)
    (h : admit = false ∨ pressureLevel ≥ 2) :
    diskHydrateAdmissible admit pressureLevel = false := by
  unfold diskHydrateAdmissible
  rcases h with h1 | h2
  · simp [h1]
  · have hlt : decide (pressureLevel < 2) = false := decide_eq_false (by omega)
    simp [hlt]

def diskPrefetchLimit (admit : Bool) (pressureLevel : Nat) : Nat :=
  if !admit || pressureLevel ≥ 2 then 0
  else if pressureLevel = 1 then 1
  else 2

theorem disk_prefetch_zero_under_high_pressure
    (admit : Bool) (pressureLevel : Nat)
    (h : admit = false ∨ pressureLevel ≥ 2) :
    diskPrefetchLimit admit pressureLevel = 0 := by
  unfold diskPrefetchLimit
  rcases h with h1 | h2
  · simp [h1]
  · have hge : decide (pressureLevel ≥ 2) = true := decide_eq_true h2
    simp [hge]

theorem disk_prefetch_limit_monotone
    (admit : Bool) (p1 p2 : Nat) (hle : p1 ≤ p2) :
    diskPrefetchLimit admit p2 ≤ diskPrefetchLimit admit p1 := by
  unfold diskPrefetchLimit
  cases admit <;> simp only [Bool.not_false, Bool.not_true, Bool.true_or, Bool.false_or, ↓reduceIte]
  · exact Nat.le_refl 0
  · simp only [decide_eq_true_eq] at *
    repeat (split <;> try omega)

-- ============================================================================
-- 4. Unbounded Mode-Selector Speculative Cap & Multi-Choice Fanout (RT-155, RT-156)
-- ============================================================================

def adaptiveSpecCap (baseMaxW : Nat) (admit : Bool) (pressureLevel : Nat) : Nat :=
  if !admit || pressureLevel ≥ 2 || baseMaxW = 0 then 0
  else if pressureLevel = 1 then min baseMaxW (max 1 (baseMaxW / 2))
  else baseMaxW

theorem adaptive_spec_cap_bounded
    (baseMaxW : Nat) (admit : Bool) (pressureLevel : Nat) :
    adaptiveSpecCap baseMaxW admit pressureLevel ≤ baseMaxW := by
  unfold adaptiveSpecCap
  repeat (split <;> try omega)

theorem adaptive_spec_cap_zero_when_high_or_denied
    (baseMaxW : Nat) (admit : Bool) (pressureLevel : Nat)
    (h : admit = false ∨ pressureLevel ≥ 2) :
    adaptiveSpecCap baseMaxW admit pressureLevel = 0 := by
  unfold adaptiveSpecCap
  rcases h with h1 | h2
  · simp [h1]
  · have hge : decide (pressureLevel ≥ 2) = true := decide_eq_true h2
    simp [hge]

theorem adaptive_spec_cap_monotone
    (baseMaxW : Nat) (admit : Bool) (p1 p2 : Nat) (hle : p1 ≤ p2) :
    adaptiveSpecCap baseMaxW admit p2 ≤ adaptiveSpecCap baseMaxW admit p1 := by
  unfold adaptiveSpecCap
  cases admit <;> simp only [Bool.not_false, Bool.not_true, Bool.true_or, Bool.false_or, ↓reduceIte]
  · exact Nat.le_refl 0
  · simp only [Bool.or_eq_true, decide_eq_true_eq] at *
    repeat (split <;> try omega)

def fanoutAdmissible (admit : Bool) (pressureLevel : Nat) (memGovOk : Bool) (nChoices : Nat) : Bool :=
  admit && memGovOk && decide (pressureLevel < 3) && decide (nChoices ≥ 1)

theorem fanout_denied_when_breaker_critical_or_mem_denied
    (admit memGovOk : Bool) (pressureLevel nChoices : Nat)
    (h : admit = false ∨ memGovOk = false ∨ pressureLevel ≥ 3) :
    fanoutAdmissible admit pressureLevel memGovOk nChoices = false := by
  unfold fanoutAdmissible
  rcases h with h1 | h2 | h3
  · simp [h1]
  · simp [h2]
  · have hlt : decide (pressureLevel < 3) = false := decide_eq_false (by omega)
    simp [hlt]

def fanoutWidthCap (reqN : Nat) (admit : Bool) (pressureLevel : Nat) : Nat :=
  if !admit || pressureLevel ≥ 3 || reqN = 0 then 0
  else if pressureLevel = 2 then min reqN 1
  else if pressureLevel = 1 then max 1 (min reqN ((reqN + 1) / 2))
  else reqN

theorem fanout_width_cap_bounded
    (reqN : Nat) (admit : Bool) (pressureLevel : Nat) :
    fanoutWidthCap reqN admit pressureLevel ≤ reqN := by
  unfold fanoutWidthCap
  simp only [Bool.or_eq_true, decide_eq_true_eq] at *
  repeat (split <;> try omega)

theorem fanout_width_cap_monotone
    (reqN : Nat) (admit : Bool) (p1 p2 : Nat) (hle : p1 ≤ p2) :
    fanoutWidthCap reqN admit p2 ≤ fanoutWidthCap reqN admit p1 := by
  unfold fanoutWidthCap
  cases admit <;> simp only [Bool.not_false, Bool.not_true, Bool.true_or, Bool.false_or, ↓reduceIte]
  · exact Nat.le_refl 0
  · simp only [Bool.or_eq_true, decide_eq_true_eq] at *
    repeat (split <;> try omega)

-- ============================================================================
-- 5. Unbounded Context-Shield TTL Ceiling & Pin Demotion (RT-157)
-- ============================================================================

def minShieldTtlMs : Nat := 5000

def shieldTtlCapMs (admit : Bool) (pressureLevel : Nat) : Nat :=
  if !admit || pressureLevel ≥ 3 then 15000
  else if pressureLevel = 2 then 60000
  else if pressureLevel = 1 then 300000
  else 3600000

def cartridgePinAdmissible (admit : Bool) (pressureLevel : Nat) : Bool :=
  admit && decide (pressureLevel < 2)

def shieldEffectiveTtlMs
    (rawTtl : Nat) (admit : Bool) (pressureLevel : Nat) : Nat :=
  let cap := shieldTtlCapMs admit pressureLevel
  let clamped := if rawTtl > cap then cap else rawTtl
  max minShieldTtlMs clamped

theorem cartridge_pin_demoted_under_high_pressure
    (admit : Bool) (pressureLevel : Nat)
    (h : admit = false ∨ pressureLevel ≥ 2) :
    cartridgePinAdmissible admit pressureLevel = false := by
  unfold cartridgePinAdmissible
  rcases h with h1 | h2
  · simp [h1]
  · have hlt : decide (pressureLevel < 2) = false := decide_eq_false (by omega)
    simp [hlt]

theorem shield_ttl_cap_monotone
    (admit : Bool) (p1 p2 : Nat) (hle : p1 ≤ p2) :
    shieldTtlCapMs admit p2 ≤ shieldTtlCapMs admit p1 := by
  unfold shieldTtlCapMs
  cases admit <;> simp only [Bool.not_false, Bool.not_true, Bool.true_or, Bool.false_or, ↓reduceIte]
  · exact Nat.le_refl 15000
  · simp only [decide_eq_true_eq] at *
    repeat (split <;> try omega)

theorem shield_ttl_strictly_bounded_unbounded_input
    (rawTtl : Nat) (admit : Bool) (pressureLevel : Nat) :
    minShieldTtlMs ≤ shieldEffectiveTtlMs rawTtl admit pressureLevel ∧
    shieldEffectiveTtlMs rawTtl admit pressureLevel ≤ shieldTtlCapMs admit pressureLevel := by
  unfold shieldEffectiveTtlMs shieldTtlCapMs minShieldTtlMs
  cases admit <;> simp only [Bool.not_false, Bool.not_true, Bool.true_or, Bool.false_or, ↓reduceIte]
  · repeat (split <;> try omega)
  · repeat (split <;> try omega)

-- ============================================================================
-- 6. Unbounded Bounded Tape-Cache Eviction & Adaptive Policy Contraction (RT-158)
-- ============================================================================

def tapeCacheInsertBounded (curEntries maxEntries : Nat) : Nat :=
  let cap := max 1 maxEntries
  let base := if curEntries ≥ cap then 0 else curEntries
  base + 1

theorem tape_cache_insert_always_bounded
    (curEntries maxEntries : Nat) :
    tapeCacheInsertBounded curEntries maxEntries ≤ max 1 maxEntries := by
  unfold tapeCacheInsertBounded
  dsimp only
  split <;> omega

def adaptiveLmSpecMaxBatch (baseLm : Nat) (admit : Bool) (pressureLevel : Nat) : Nat :=
  if admit && pressureLevel = 0 then baseLm
  else if admit && pressureLevel = 1 then min baseLm (max 8 (baseLm / 2))
  else min baseLm 8

theorem adaptive_lm_batch_monotone
    (baseLm : Nat) (admit : Bool) (p1 p2 : Nat) (hle : p1 ≤ p2) :
    adaptiveLmSpecMaxBatch baseLm admit p2 ≤ adaptiveLmSpecMaxBatch baseLm admit p1 := by
  unfold adaptiveLmSpecMaxBatch
  cases admit <;> simp only [Bool.false_and, Bool.true_and]
  · simp only [Bool.false_eq_true, ↓reduceIte]
    exact Nat.le_refl _
  · simp only [decide_eq_true_eq] at *
    repeat (split <;> try omega)

-- ============================================================================
-- 7. Unbounded Patch Composition on `tao3k/lean-poo` (`LeanPoo.Proof.Batch`)
-- ============================================================================

inductive DispatchSlot where
  | lmSpecMaxBatch
  | mv8MaxBatch
  | gdnReadonlyMaxB
  | tapeCacheMaxEntries
  | shieldTtlCap
  deriving Repr, DecidableEq

abbrev DispatchSlotType : DispatchSlot → Type
  | .lmSpecMaxBatch      => Nat
  | .mv8MaxBatch         => Nat
  | .gdnReadonlyMaxB     => Nat
  | .tapeCacheMaxEntries => Nat
  | .shieldTtlCap        => Nat

abbrev DispatchState := (s : DispatchSlot) → DispatchSlotType s

def recordDispatchResidencyPatch (lm mv8 gdn tc ttl : Nat) :
    Patch DispatchSlot DispatchSlotType :=
  Patch.setMany
    [ ⟨.lmSpecMaxBatch, lm⟩
    , ⟨.mv8MaxBatch, mv8⟩
    , ⟨.gdnReadonlyMaxB, gdn⟩
    , ⟨.tapeCacheMaxEntries, tc⟩
    , ⟨.shieldTtlCap, ttl⟩ ]

theorem dispatch_residency_patch_exact_unbounded
    (st : DispatchState) (lm mv8 gdn tc ttl : Nat) :
    let st' := (recordDispatchResidencyPatch lm mv8 gdn tc ttl).apply st
    st' .lmSpecMaxBatch = lm ∧
    st' .mv8MaxBatch = mv8 ∧
    st' .gdnReadonlyMaxB = gdn ∧
    st' .tapeCacheMaxEntries = tc ∧
    st' .shieldTtlCap = ttl := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩ <;>
    simp [recordDispatchResidencyPatch, Patch.setMany, Patch.composeAll, Patch.then, Patch.empty, Patch.set]

theorem dispatch_residency_patch_batch_fold_sound
    (obj : ProofObject DispatchSlot DispatchSlotType)
    (patches : List (Patch DispatchSlot DispatchSlotType)) :
    append obj (Patch.composeAll patches) = patches.foldl append obj :=
  append_composeAll obj patches

-- ============================================================================
-- 8. Live Constructive Backward-Search Refutation (`LeanPoo.Verification.BackwardSearch`)
-- ============================================================================

section BackwardAdversarialRefutation

open LeanPoo.Verification

structure DispatchReplayState where
  breakerOpen : Bool
  memGovOk : Bool
  pressureLvl : Nat
  replayAdmitted : Bool
  deriving DecidableEq, Repr

private def dispatchReplayInit : DispatchReplayState :=
  { breakerOpen := true, memGovOk := true, pressureLvl := 2, replayAdmitted := false }

private def dispatchReplayBad : DispatchReplayState :=
  { breakerOpen := true, memGovOk := true, pressureLvl := 2, replayAdmitted := true }

private def dispatchReplaySafeClosed : DispatchReplayState :=
  { breakerOpen := false, memGovOk := true, pressureLvl := 2, replayAdmitted := false }

private def dispatchReplaySafeAdmitted : DispatchReplayState :=
  { breakerOpen := false, memGovOk := true, pressureLvl := 2, replayAdmitted := true }

private def dispatchReplayUniverse : List DispatchReplayState :=
  [dispatchReplayInit, dispatchReplayBad, dispatchReplaySafeClosed, dispatchReplaySafeAdmitted]

def invSafeReplay (st : DispatchReplayState) : Prop :=
  st.replayAdmitted = true → st.breakerOpen = false ∧ st.memGovOk = true ∧ st.pressureLvl < 3

private def buggyDispatchReplayStep (s : DispatchReplayState) : List (String × DispatchReplayState) :=
  (if s.breakerOpen && !s.replayAdmitted then
    [("close-breaker", { s with breakerOpen := false }),
     ("open-breaker-replay-bug", { s with replayAdmitted := true })]
   else [])

private def fixedDispatchReplayStep (s : DispatchReplayState) : List (String × DispatchReplayState) :=
  (if s.breakerOpen && !s.replayAdmitted then
    [("close-breaker", { s with breakerOpen := false })]
   else if !s.breakerOpen && s.memGovOk && s.pressureLvl < 3 && !s.replayAdmitted then
    [("admit-replay-guarded", { s with replayAdmitted := true })]
   else [])

private def buggyDispatchReplaySys : BackwardSystem DispatchReplayState String :=
  BackwardSystem.ofForwardStep (fun s => s == dispatchReplayInit) dispatchReplayUniverse buggyDispatchReplayStep

private def fixedDispatchReplaySys : BackwardSystem DispatchReplayState String :=
  BackwardSystem.ofForwardStep (fun s => s == dispatchReplayInit) dispatchReplayUniverse fixedDispatchReplayStep

private def buggyDispatchRefutation : BackwardRefuteResult DispatchReplayState String :=
  backwardSearch buggyDispatchReplaySys [dispatchReplayBad] 4 16

/-- Live constructive refutation: `backwardSearch` synthesizes a concrete
1-step attack trace (`open-breaker-replay-bug`) refuting `invSafeReplay` on a
buggy governor that omits the `breakerOpen` fence before GPU replay admission. -/
theorem thm_backward_search_refutes_buggy_open_replay :
    ¬ (∀ s : DispatchReplayState,
        Reachable buggyDispatchReplaySys.isInit buggyDispatchReplaySys.stepRel s →
        invSafeReplay s) := by
  apply backwardSearch_refutes_invariant
    buggyDispatchReplaySys [dispatchReplayBad] invSafeReplay 4 16 ((16 + 1 + 1) * 16)
    { initial := dispatchReplayInit
      steps := [("open-breaker-replay-bug", dispatchReplayBad)] }
  · intro s hs hInv
    simp only [List.mem_singleton] at hs
    subst hs
    have ⟨hOpen, _, _⟩ := hInv rfl
    cases hOpen
  · rfl

/-- On the fixed governor, `backwardSearch` exhaustively verifies no open-breaker
replay violation is reachable. -/
theorem thm_backward_search_fixed_replay_exhausts :
    (backwardSearch fixedDispatchReplaySys [dispatchReplayBad] 4 16).isRefuted = false :=
  rfl

private def exportedDispatchAttackJson : String :=
  match buggyDispatchRefutation with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("breakerOpen", Lean.Json.bool s.breakerOpen),
           ("memGovOk", Lean.Json.bool s.memGovOk),
           ("pressureLvl", Lean.Json.num s.pressureLvl),
           ("replayAdmitted", Lean.Json.bool s.replayAdmitted)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedDispatchAttackJson).isOk == true
#guard (exportedDispatchAttackJson.splitOn "open-breaker-replay-bug").length > 1

end BackwardAdversarialRefutation

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  dispatchResidencyGovernorEntry
  proves: [c4_dispatch_residency_policy_verified, zero_gpu_bypass_highest_priority,
           fail_closed_when_denied_or_critical, replay_denied_when_breaker_critical_or_mem_denied,
           disk_hydrate_denied_under_high_pressure, disk_prefetch_limit_monotone,
           thm_backward_search_refutes_buggy_open_replay,
           thm_backward_search_fixed_replay_exhausts]

end Kontinuum.DispatchResidencyZeroLegacySafety
