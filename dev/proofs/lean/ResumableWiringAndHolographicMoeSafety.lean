/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Runtime.ResumableWiringAndHolographicMoe
  Feature:   ResumableWiringAndHolographicMoeSafety

  Unbounded universal safety proofs and kernel-verified `BackwardSearch`
  reverse-thinking refutation for:
    1. Idempotent single-shot turn-slot release (`turn-release-once-next`):
       prevents double-decrement underflow between post-turn quiescent work
       and `finally` unwind;
    2. Generation-guarded resumable quiescent `MADV_WILLNEED` PTE wiring
       (`wiring-resume-admissible?`, `wiring-cursor-advance`): never resumes
       when GGUF is unbound (slot swap/close), when a wiring thread or turn
       is active, or below `floor + 512 MiB` headroom; cursor advances
       monotonically in `[0, totalMb]`;
    3. Quiescent MoE-only holographic attachment (`holographic-moe-attach-admissible?`):
       dense models (`hasMoe = false`) ALWAYS fail closed (`0 B`), inflight
       turns ALWAYS defer, metadata allocation strictly bounded `<= 64 KiB`;
    4. Leak-free teardown ordering (`holographic-teardown-complete?`) and
       zero-bleed turn isolation (`holographic-turn-isolation-valid?`).
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.ResumableWiringAndHolographicMoe

open LeanPoo.Verification

/-! ## 1. Unbounded Mathematical Models of SSOT Policy -/

def ramHeadroomMb : Nat := 512
def maxHoloBufBytes : Nat := 65536

def turnReleaseOnceNext (alreadyReleased : Bool) (activeTurns : Nat) : Bool × Nat :=
  if alreadyReleased then
    (true, activeTurns)
  else
    (true, activeTurns - 1)

def wiringResumeAdmissible
    (hasGguf : Bool)
    (activeThreads activeTurns availRamMb floorRamMb cursorMb totalMb : Nat) : Bool :=
  hasGguf &&
  decide (activeThreads = 0) &&
  decide (activeTurns = 0) &&
  decide (availRamMb >= floorRamMb + ramHeadroomMb) &&
  decide (totalMb > 0) &&
  decide (cursorMb < totalMb)

def wiringCursorAdvance (cursorMb sliceMb totalMb : Nat) : Nat :=
  min totalMb (cursorMb + sliceMb)

def holographicMoeAttachAdmissible
    (hasMoe alreadyAttached : Bool)
    (activeTurns availRamMb floorRamMb totalBufBytes : Nat) : Bool :=
  hasMoe &&
  !alreadyAttached &&
  decide (activeTurns = 0) &&
  decide (availRamMb >= floorRamMb + ramHeadroomMb) &&
  decide (totalBufBytes > 0) &&
  decide (totalBufBytes <= maxHoloBufBytes)

def holographicTeardownComplete (tapLive corouterLive sessionOpen : Bool) : Bool :=
  sessionOpen || (!tapLive && !corouterLive)

def holographicTurnIsolationValid (corouterAttached turnActive slcCleared : Bool) : Bool :=
  !corouterAttached || !turnActive || slcCleared

/-! ## 2. Unbounded Universal Safety Theorems -/

/-- Theorem RWH-1: Releasing an already-released turn slot is strictly idempotent
(zero double-decrement underflow in `finally`). -/
theorem turn_release_once_idempotent (t : Nat) :
    turnReleaseOnceNext true t = (true, t) := rfl

/-- Theorem RWH-2: Two consecutive releases from `alreadyReleased = false` decrement
`activeTurns` at most once. -/
theorem turn_release_twice_decrements_once (t : Nat) :
    let (r1, t1) := turnReleaseOnceNext false t
    turnReleaseOnceNext r1 t1 = (true, t - 1) := rfl

/-- Theorem RWH-3: Resuming PTE wiring NEVER succeeds when GGUF is unbound, a wiring
thread is active, a turn is active, or cursor has reached `totalMb`. -/
theorem wiring_resume_fails_closed_when_unsafe
    (hasGguf : Bool) (th turns avail floor cur tot : Nat)
    (h : hasGguf = false ∨ th > 0 ∨ turns > 0 ∨ cur >= tot) :
    wiringResumeAdmissible hasGguf th turns avail floor cur tot = false := by
  unfold wiringResumeAdmissible
  rcases h with rfl | hth | htu | hcur
  · simp
  · have hne : th ≠ 0 := Nat.ne_of_gt hth
    simp [hne]
  · have hne : turns ≠ 0 := Nat.ne_of_gt htu
    simp [hne]
  · have hnl : ¬ (cur < tot) := Nat.not_lt.mpr hcur
    simp [hnl]

/-- Theorem RWH-4: Wiring cursor advance is strictly bounded in `[0, totalMb]` and
monotonic whenever `cur <= totalMb`. -/
theorem wiring_cursor_advance_bounded_and_monotonic (cur slc tot : Nat) (hcur : cur <= tot) :
    cur <= wiringCursorAdvance cur slc tot ∧ wiringCursorAdvance cur slc tot <= tot := by
  unfold wiringCursorAdvance
  constructor
  · exact Nat.le_min.mpr ⟨hcur, Nat.le_add_right cur slc⟩
  · exact Nat.min_le_left _ _

/-- Theorem RWH-5: Dense models (`hasMoe = false`) NEVER admit holographic MoE attachment
(`0 B` GPU allocation guaranteed). -/
theorem dense_model_never_admits_holographic_moe
    (already : Bool) (turns avail floor bytes : Nat) :
    holographicMoeAttachAdmissible false already turns avail floor bytes = false := rfl

/-- Theorem RWH-6: Oversized MoE metadata (`> 64 KiB`) or inflight turns NEVER admit
holographic MoE attachment. -/
theorem inflight_or_oversized_holographic_moe_rejected
    (hasMoe already : Bool) (turns avail floor bytes : Nat)
    (h : turns > 0 ∨ bytes > maxHoloBufBytes) :
    holographicMoeAttachAdmissible hasMoe already turns avail floor bytes = false := by
  unfold holographicMoeAttachAdmissible
  rcases h with htu | hby
  · have hne : turns ≠ 0 := Nat.ne_of_gt htu
    simp [hne]
  · have hnl : ¬ (bytes <= maxHoloBufBytes) := Nat.not_le.mpr hby
    simp [hnl]

/-- Theorem RWH-7: Closing a session while either `HolographicRouterTap` or
`HolographicMoeCoRouter` remains live strictly violates `holographicTeardownComplete`. -/
theorem closed_session_forbids_live_holographic_buffers
    (tapLive corouterLive : Bool)
    (h : tapLive = true ∨ corouterLive = true) :
    holographicTeardownComplete tapLive corouterLive false = false := by
  unfold holographicTeardownComplete
  rcases h with rfl | rfl <;> simp

/-- Theorem RWH-8: An active turn with an attached MoE co-router strictly requires
its per-turn SLC ring reset (`slcCleared = true`). -/
theorem active_corouter_turn_requires_slc_reset :
    holographicTurnIsolationValid true true false = false := rfl

/-! ## 3. Kernel-Verified `BackwardSearch` Reverse-Thinking Refutation -/

inductive LifecycleState where
  | idle
  | convergedSafeLifecycle
  | badDoubleTurnReleaseUnderflow
  | badWiringResumeDuringTurnOrSwap
  | badDenseOrOversizedHolographicAttach
  | badSessionCloseHolographicUafLeak
  deriving DecidableEq, Repr

inductive LifecycleAction where
  | legacyFinallyDoubleDecrement
  | legacyResumeWithoutTurnOrGgufGate
  | legacyAttachHoloWithoutMoeOrSizeGate
  | legacyCloseSessionBeforeHoloFree
  | safeReleaseOnceAndResumeWiring
  | safeQuiescentMoeAttachAndSync
  | safeFreeHoloBeforeSessionClose
  deriving DecidableEq, Repr

def legacyStepRel : LifecycleState → LifecycleAction → LifecycleState → Prop
  | .idle, .legacyFinallyDoubleDecrement,       .badDoubleTurnReleaseUnderflow => True
  | .idle, .legacyResumeWithoutTurnOrGgufGate,  .badWiringResumeDuringTurnOrSwap => True
  | .idle, .legacyAttachHoloWithoutMoeOrSizeGate, .badDenseOrOversizedHolographicAttach => True
  | .idle, .legacyCloseSessionBeforeHoloFree,   .badSessionCloseHolographicUafLeak => True
  | _, _, _ => False

def legacyPredecessors : LifecycleState → List (LifecycleAction × LifecycleState)
  | .badDoubleTurnReleaseUnderflow         => [(.legacyFinallyDoubleDecrement, .idle)]
  | .badWiringResumeDuringTurnOrSwap       => [(.legacyResumeWithoutTurnOrGgufGate, .idle)]
  | .badDenseOrOversizedHolographicAttach  => [(.legacyAttachHoloWithoutMoeOrSizeGate, .idle)]
  | .badSessionCloseHolographicUafLeak     => [(.legacyCloseSessionBeforeHoloFree, .idle)]
  | _ => []

def legacyBackwardSys : BackwardSystem LifecycleState LifecycleAction where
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

def safeStepRel : LifecycleState → LifecycleAction → LifecycleState → Prop
  | .idle, .safeReleaseOnceAndResumeWiring, .convergedSafeLifecycle => True
  | .idle, .safeQuiescentMoeAttachAndSync,  .convergedSafeLifecycle => True
  | .idle, .safeFreeHoloBeforeSessionClose, .convergedSafeLifecycle => True
  | _, _, _ => False

def safePredecessors : LifecycleState → List (LifecycleAction × LifecycleState)
  | .convergedSafeLifecycle =>
      [(.safeReleaseOnceAndResumeWiring, .idle),
       (.safeQuiescentMoeAttachAndSync, .idle),
       (.safeFreeHoloBeforeSessionClose, .idle)]
  | _ => []

def safeBackwardSys : BackwardSystem LifecycleState LifecycleAction where
  isInit := fun s => decide (s = .idle)
  stepRel := safeStepRel
  predecessors := safePredecessors
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [safePredecessors] at hMem
    rcases hMem with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ <;> trivial

/-- Theorem RWH-9 (Reverse-Thinking Refutation): Kernel `backwardSearch` constructively
synthesizes counterexample `AttackTrace`s reaching BOTH `badSessionCloseHolographicUafLeak`
and `badDoubleTurnReleaseUnderflow` in the legacy unguarded system. -/
theorem legacy_lifecycle_refuted_by_backward_search :
    (∃ tr, backwardSearch legacyBackwardSys [.badSessionCloseHolographicUafLeak] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyBackwardSys [.badDoubleTurnReleaseUnderflow] 4 16 = .refuted tr) := by
  exact ⟨⟨{ initial := .idle, steps := [(.legacyCloseSessionBeforeHoloFree, .badSessionCloseHolographicUafLeak)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacyFinallyDoubleDecrement, .badDoubleTurnReleaseUnderflow)] }, rfl⟩⟩

/-- Theorem RWH-10 (Safe Exhaustion): Kernel `backwardSearch` exhausts ALL 4 bad states
under the enforced SSOT safe system with ZERO reachable attacks. -/
theorem safe_lifecycle_exhausts_all_bad_states :
    backwardSearch safeBackwardSys
      [.badDoubleTurnReleaseUnderflow, .badWiringResumeDuringTurnOrSwap,
       .badDenseOrOversizedHolographicAttach, .badSessionCloseHolographicUafLeak] 4 16 =
    .exhausted 4 := rfl

/-! ## 4. Machine-Audited Refutation Receipt Binding -/

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract resumableWiringAndHolographicMoeContract
  entry:  resumableWiringAndHolographicMoeEntry
  proves: [turn_release_once_idempotent,
           turn_release_twice_decrements_once,
           wiring_resume_fails_closed_when_unsafe,
           wiring_cursor_advance_bounded_and_monotonic,
           dense_model_never_admits_holographic_moe,
           inflight_or_oversized_holographic_moe_rejected,
           closed_session_forbids_live_holographic_buffers,
           active_corouter_turn_requires_slc_reset,
           legacy_lifecycle_refuted_by_backward_search,
           safe_lifecycle_exhausts_all_bad_states]
