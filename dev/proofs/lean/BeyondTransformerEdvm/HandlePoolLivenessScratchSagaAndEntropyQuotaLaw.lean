import LeanPoo.Object.MOP
import LeanPoo.Object.CodeBoundMOP
import LeanPoo.Business.Interface
import LeanPoo.Business.Combinators
import LeanPoo.Business.Syntax
import LeanPoo.Business.Projection
import LeanPoo.Business.Monitor
import LeanPoo.Business.Composition
import LeanPoo.Business.Governance
import LeanPoo.Proof.Gerbil.RuntimeCacheAlignment

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Refutation, Generational Handle-Pool Liveness, Atomic MoE Scratch
Reallocation Saga, Entropy-Weighted Layer Quota Positivity Conservation,
Dual-Channel Residency Dispatch Coherence, and Cross-Subsystem Product
Non-Interference
(`dev/proofs/lean/BeyondTransformerEdvm/HandlePoolLivenessScratchSagaAndEntropyQuotaLaw.lean`).

Built directly on `LeanPoo` (`LeanPoo.Object.{MOP, CodeBoundMOP}`,
`LeanPoo.Business.{Interface, Combinators, Syntax, Projection, Monitor, Composition, Governance}`,
and `LeanPoo.Proof.Gerbil.RuntimeCacheAlignment`):

  1. **Generational Device Handle Pool Live-Slot Sentinel
     (`std/lease/execution-residency-governor.ss`)**:
     - Constructively disproves (`refuteBusinessThreats_disproves_safety`)
       storing the bumped release generation `ng` inside `slot-gens` without
       distinguishing live vs free slots, which permits a forged free-slot
       token to pass `valid-token?` and `release-buf!` and duplicate a slot
       on the free list.
     - Certifies the live-sentinel (`slot-gens[sid] := 0` on release)
       `RuntimeMonitor` (`enforceTrace_preserves_inv`) and instantiates
       `LeanPoo.Business.StrictUncertaintyLeaseLaw` / `BoundedLeaseLaw`.
  2. **Wavefront MoE Scratch Reallocation Atomic Swap & Drain Saga
     (`runtime/wavefront/device-program-waves.ss`)**:
     - Constructively disproves (`refuteBusinessThreats_disproves_safety`)
       overwriting `(moe-tmp-buf := -1, moe-tmp-bytes := need)` and freeing
       the live `old` buffer when `gpu-prog-alloc-raw-buf!` fails (`nb < 0`).
     - Certifies the atomic commit-or-preserve `RuntimeMonitor` (draining
       pending GPU commits before freeing `old`) and instantiates
       `LeanPoo.Business.PivotSagaLaw`.
  3. **Entropy-Weighted Layer Quota Positivity & Wired-Byte Conservation
     (`std/lease/entropy-weighted-layer-quota.ss`)**:
     - Constructively disproves (`refuteBusinessThreats_disproves_safety`)
       aggregate wired-byte rebalance checks that omit per-layer `cap[l] >= 1`
       and `stride[l] > 0`, enabling negative-cap budget smuggling.
     - Certifies the strict-positivity `RuntimeMonitor` and proves
       shrink-before-grow midpoint non-negativity and byte conservation.
  4. **Dual-Channel `Std.Protocols.DispatchGuard` Coherence for Residency
     Governors (`std/lease/execution-residency-governor.ss`,
      `std/lease/dispatch-residency-governor.ss`,
      `std/lease/entropy-weighted-layer-quota.ss`)**:
     - Constructively disproves (`refuteBusinessThreats_disproves_safety`)
       single-channel generation guards that ignore tracked protocol epochs.
     - Certifies the dual-channel `(objectRevision, trackedEpoch)`
       `RuntimeMonitor` aligned with `LeanPoo.Proof.Gerbil.RuntimeCacheAlignment`.
  5. **Cross-Subsystem Product Composition (`LeanPoo.Business.Composition`)**:
     - Composes `safeHandlePoolSpec.product safeMoeScratchSpec` and proves
       joint trace soundness, bilateral `SliceNonInterference`, and zero active
       threats on safe states.

Zero `sorry`, zero axioms, zero `native_decide`, zero SMT in the proof TCB.
-/

namespace BeyondTransformerEdvm.HandlePoolLivenessScratchSagaAndEntropyQuotaLaw

open LeanPoo.Object
open LeanPoo.Object.MethodCombination
open LeanPoo.Business
open LeanPoo.Proof
open LeanPoo.Functional.Transformation
open LeanPoo.Verification
open scoped LeanPoo.Business.Syntax

/-- Lift a finite action list and deterministic partial step into a
`BackwardSystem` successor list. -/
def forwardEdges {S A : Type} (actions : List A) (step : S → A → Option S) (s : S) :
    List (A × S) :=
  actions.filterMap fun a =>
    match step s a with
    | some s' => some (a, s')
    | none => none

/-! ## Section 1: Generational Device Handle Pool Live-Slot Sentinel -/

/-- Single-slot generational handle-pool state mirroring `device-handle-pool`
in `std/lease/execution-residency-governor.ss`. -/
structure HandlePoolSlotState where
  slotLive : Bool
  slotGenStored : Nat
  globalGen : Nat
  freeListCopies : Nat
  deriving DecidableEq, BEq, Repr

/-- Effects acting on a single handle-pool slot. -/
inductive HandlePoolEffect where
  | acquireSlot
  | releaseWithLiveToken
  | releaseWithFreedGenerationToken
  deriving DecidableEq, BEq, Repr

def allHandlePoolEffects : List HandlePoolEffect :=
  [.acquireSlot, .releaseWithLiveToken, .releaseWithFreedGenerationToken]

/-- Pre-fix buggy transition: `device-handle-pool-release-buf!` stored the
bumped generation `ng` into `slot-gens` even while the slot sat on `free-list`,
so a subsequent `release-buf!` presenting `ng` matched `cur = tgen` and pushed
a duplicate entry onto `free-list`. -/
def buggyHandlePoolStep (s : HandlePoolSlotState) (e : HandlePoolEffect) :
    Option HandlePoolSlotState :=
  match e with
  | .acquireSlot =>
      if s.slotLive || s.globalGen ≥ 4 then none
      else
        let ng := s.globalGen + 1
        some { slotLive := true, slotGenStored := ng, globalGen := ng, freeListCopies := 0 }
  | .releaseWithLiveToken =>
      if !s.slotLive || s.globalGen ≥ 4 || s.freeListCopies ≥ 2 then none
      else
        let ng := s.globalGen + 1
        some { slotLive := false, slotGenStored := ng, globalGen := ng,
               freeListCopies := s.freeListCopies + 1 }
  | .releaseWithFreedGenerationToken =>
      if s.slotGenStored > 0 && s.globalGen < 4 && s.freeListCopies < 2 then
        let ng := s.globalGen + 1
        some { slotLive := false, slotGenStored := ng, globalGen := ng,
               freeListCopies := s.freeListCopies + 1 }
      else none

def handlePoolInit : HandlePoolSlotState :=
  { slotLive := false, slotGenStored := 0, globalGen := 1, freeListCopies := 0 }

def allHandlePoolStates : List HandlePoolSlotState :=
  [ { slotLive := false, slotGenStored := 0, globalGen := 1, freeListCopies := 0 },
    { slotLive := true,  slotGenStored := 2, globalGen := 2, freeListCopies := 0 },
    { slotLive := false, slotGenStored := 3, globalGen := 3, freeListCopies := 1 },
    { slotLive := false, slotGenStored := 4, globalGen := 4, freeListCopies := 2 },
    { slotLive := true,  slotGenStored := 4, globalGen := 4, freeListCopies := 0 } ]

def handlePoolDuplicateFreeThreat : ThreatGoal HandlePoolSlotState :=
  threat_query "handle-pool-duplicate-free-list-from-freed-generation" (s : HandlePoolSlotState)
    severity: "critical"
    ?- (decide (s.freeListCopies > 1) || (!s.slotLive && decide (s.slotGenStored > 0)))

def buggyHandlePoolSpec : BusinessSpec HandlePoolSlotState HandlePoolEffect where
  name := "buggy-generational-device-handle-pool"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyHandlePoolStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [handlePoolDuplicateFreeThreat]

def buggyHandlePoolSys : BackwardSystem HandlePoolSlotState HandlePoolEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == handlePoolInit)
    allHandlePoolStates
    (forwardEdges allHandlePoolEffects buggyHandlePoolStep)

/-- **Constructive Refutation #1 (`refuteBusinessThreats_disproves_safety`)**:
Executing `acquireSlot -> releaseWithLiveToken -> releaseWithFreedGenerationToken`
reaches `freeListCopies = 2` (and `slotLive = false` with `slotGenStored > 0`),
constructively disproving safety of the pre-fix `slot-gens := ng` design. -/
theorem handle_pool_free_generation_double_release_refuted :
    ∃ tr, refuteBusinessThreats buggyHandlePoolSpec buggyHandlePoolSys allHandlePoolStates 6 128 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyHandlePoolSys.isInit buggyHandlePoolSys.stepRel s →
        buggyHandlePoolSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyHandlePoolSpec buggyHandlePoolSys allHandlePoolStates 6 128).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyHandlePoolSpec buggyHandlePoolSys allHandlePoolStates 6 128 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggyHandlePoolSpec buggyHandlePoolSys allHandlePoolStates 6 128 tr h⟩

/-- Fixed live-sentinel transition: releasing a live slot clears
`slotGenStored := 0` (the strict free-slot sentinel) while advancing `globalGen`,
so any token bearing `0` or a stale/freed generation is unconditionally rejected. -/
def safeHandlePoolStep (s : HandlePoolSlotState) (e : HandlePoolEffect) :
    Option HandlePoolSlotState :=
  match e with
  | .acquireSlot =>
      if s.slotLive then none
      else
        let ng := s.globalGen + 1
        some { slotLive := true, slotGenStored := ng, globalGen := ng, freeListCopies := 0 }
  | .releaseWithLiveToken =>
      if s.slotLive && decide (s.slotGenStored > 0) then
        let ng := s.globalGen + 1
        some { slotLive := false, slotGenStored := 0, globalGen := ng, freeListCopies := 1 }
      else none
  | .releaseWithFreedGenerationToken =>
      none

def safeHandlePoolInv (s : HandlePoolSlotState) : Prop :=
  s.freeListCopies ≤ 1 ∧
  (s.slotLive = true → s.freeListCopies = 0 ∧ s.slotGenStored > 0) ∧
  (s.slotLive = false → s.slotGenStored = 0)

def safeHandlePoolSpec : BusinessSpec HandlePoolSlotState HandlePoolEffect where
  name := "safe-generational-device-handle-pool-live-sentinel"
  protocol :=
    { inv := safeHandlePoolInv
      authorized := fun s e => (safeHandlePoolStep s e).isSome = true
      transition := fun s e s' => safeHandlePoolStep s e = some s'
      step_sound := by
        intro s e s' _ _ hTrans
        cases e with
        | acquireSlot =>
            dsimp [safeHandlePoolStep] at hTrans
            cases hL : s.slotLive <;> simp [hL] at hTrans
            subst hTrans
            refine ⟨by dsimp; omega, ?_, ?_⟩
            · intro _; exact ⟨rfl, by dsimp; omega⟩
            · intro hF; cases hF
        | releaseWithLiveToken =>
            dsimp [safeHandlePoolStep] at hTrans
            cases hL : s.slotLive <;> simp [hL] at hTrans
            rcases hTrans with ⟨_, hEq⟩
            subst hEq
            refine ⟨by dsimp; omega, ?_, ?_⟩
            · intro hT; cases hT
            · intro _; rfl
        | releaseWithFreedGenerationToken =>
            dsimp [safeHandlePoolStep] at hTrans
            cases hTrans }
  threats := [handlePoolDuplicateFreeThreat]

def safeHandlePoolMonitor : RuntimeMonitor safeHandlePoolSpec where
  decideAuth := fun s e => (safeHandlePoolStep s e).isSome
  applyStep := safeHandlePoolStep
  sound_auth := fun _ _ hG => hG
  sound_step := fun _ _ _ _ hS => hS

/-- **Certified RuntimeMonitor Theorem**: Every enforced trace over the
live-sentinel handle pool preserves free-list uniqueness and live-slot
generation disjointness. -/
theorem handle_pool_live_sentinel_monitor_sound (s0 : HandlePoolSlotState)
    (es : List HandlePoolEffect) (hInv : safeHandlePoolSpec.protocol.inv s0) :
    safeHandlePoolSpec.protocol.inv (safeHandlePoolMonitor.enforceTrace s0 es).finalState :=
  safeHandlePoolMonitor.enforceTrace_preserves_inv s0 es hInv

/-- Bounded lease governance state for generational handle-pool residency leases,
instantiating `LeanPoo.Business.StrictUncertaintyLeaseLaw` and `BoundedLeaseLaw`. -/
structure HandleLeaseState where
  localClockMs : Nat
  authClockMs : Nat
  leaseExpiryMs : Nat
  tokenLive : Bool
  deriving DecidableEq, BEq, Repr

inductive HandleLeaseEffect where
  | useHandleUnderLease
  | releaseHandle
  deriving DecidableEq, BEq, Repr

def handleLeaseRequired (_s : HandleLeaseState) : HandleLeaseEffect → Prop
  | .useHandleUnderLease => True
  | .releaseHandle => False

def handleLeaseSpec (skewBound : Nat) : BusinessSpec HandleLeaseState HandleLeaseEffect where
  name := "device-handle-pool-bounded-lease"
  protocol :=
    { inv := fun s => s.localClockMs ≤ s.authClockMs + skewBound ∧
                      s.authClockMs ≤ s.localClockMs + skewBound
      authorized := fun s e =>
        match e with
        | .useHandleUnderLease => s.tokenLive = true ∧ s.localClockMs + skewBound ≤ s.leaseExpiryMs
        | .releaseHandle => s.tokenLive = true
      transition := fun s e s' =>
        match e with
        | .useHandleUnderLease => s' = s
        | .releaseHandle => s' = { s with tokenLive := false }
      step_sound := by
        intro s e s' hInv _ hTrans
        cases e <;> (dsimp at hTrans; subst hTrans; exact hInv) }
  threats := []

theorem device_handle_pool_strict_lease_law (skewBound : Nat) :
    StrictUncertaintyLeaseLaw (handleLeaseSpec skewBound)
      (fun s => s.localClockMs)
      (fun s => s.authClockMs)
      skewBound
      handleLeaseRequired
      (fun s _ => s.leaseExpiryMs) where
  clock_skew_bound := fun _ hInv => hInv
  local_within_strict_lease := by
    intro s e _ hAuth hReq
    cases e with
    | useHandleUnderLease => exact hAuth.2
    | releaseHandle => cases hReq

theorem device_handle_pool_bounded_lease_envelope
    (skewBound : Nat) (s : HandleLeaseState)
    (hInv : (handleLeaseSpec skewBound).protocol.inv s)
    (hAuth : (handleLeaseSpec skewBound).protocol.authorized s .useHandleUnderLease) :
    s.authClockMs ≤ s.leaseExpiryMs + skewBound :=
  (device_handle_pool_strict_lease_law skewBound).toBoundedLease.auth_within_envelope hInv hAuth trivial

/-! ## Section 2: MoE Scratch Reallocation Atomic Swap & Drain Saga -/

/-- Wavefront MoE scratch buffer state mirroring `moe-tmp-buf`, `moe-tmp-bytes`,
and `pending-commit-ticket` in `runtime/wavefront/device-program-waves.ss`. -/
structure MoeScratchState where
  hasLiveBuf : Bool
  allocatedTier : Nat
  pendingCommitActive : Bool
  freedWhilePending : Bool
  deriving DecidableEq, BEq, Repr

/-- Effects acting on the MoE scratch buffer during `gpu-prog-begin-wave!`. -/
inductive MoeScratchEffect where
  | enqueuePendingCommit
  | reallocateOk
  | reallocateFailOom
  deriving DecidableEq, BEq, Repr

def allMoeScratchEffects : List MoeScratchEffect :=
  [.enqueuePendingCommit, .reallocateOk, .reallocateFailOom]

/-- Pre-fix buggy `gpu-prog-begin-wave!` MoE scratch reallocation:
on allocation failure (`nb < 0`), it overwrote `moe-tmp-buf := -1`, set
`moe-tmp-bytes := need`, and freed the valid `old` buffer without draining. -/
def buggyMoeScratchStep (s : MoeScratchState) (e : MoeScratchEffect) :
    Option MoeScratchState :=
  match e with
  | .enqueuePendingCommit =>
      some { s with pendingCommitActive := true }
  | .reallocateOk =>
      if s.allocatedTier < 2 then
        some { hasLiveBuf := true
               allocatedTier := s.allocatedTier + 1
               pendingCommitActive := s.pendingCommitActive
               freedWhilePending := s.freedWhilePending || (s.hasLiveBuf && s.pendingCommitActive) }
      else some s
  | .reallocateFailOom =>
      if s.allocatedTier < 2 then
        some { hasLiveBuf := false
               allocatedTier := s.allocatedTier + 1
               pendingCommitActive := s.pendingCommitActive
               freedWhilePending := s.freedWhilePending || (s.hasLiveBuf && s.pendingCommitActive) }
      else some s

def moeScratchInit : MoeScratchState :=
  { hasLiveBuf := true, allocatedTier := 1, pendingCommitActive := false, freedWhilePending := false }

def allMoeScratchStates : List MoeScratchState :=
  [false, true].flatMap fun live =>
    (List.range 3).flatMap fun tier =>
      [false, true].flatMap fun pend =>
        [false, true].map fun uaf =>
          { hasLiveBuf := live, allocatedTier := tier,
            pendingCommitActive := pend, freedWhilePending := uaf }

def moeScratchCorruptionThreat : ThreatGoal MoeScratchState :=
  threat_query "moe-scratch-oom-live-buffer-destruction-or-unsync-free" (s : MoeScratchState)
    severity: "critical"
    ?- ((decide (s.allocatedTier > 0) && !s.hasLiveBuf) || s.freedWhilePending)

def buggyMoeScratchSpec : BusinessSpec MoeScratchState MoeScratchEffect where
  name := "buggy-moe-scratch-reallocation"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyMoeScratchStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [moeScratchCorruptionThreat]

def buggyMoeScratchSys : BackwardSystem MoeScratchState MoeScratchEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == moeScratchInit)
    allMoeScratchStates
    (forwardEdges allMoeScratchEffects buggyMoeScratchStep)

/-- **Constructive Refutation #2 (`refuteBusinessThreats_disproves_safety`)**:
From a healthy live MoE scratch buffer, a single allocation failure
`reallocateFailOom` leaves `hasLiveBuf = false` with `allocatedTier > 0`,
constructively disproving safety of the pre-fix `gpu-prog-begin-wave!` update. -/
theorem moe_scratch_oom_live_buffer_destruction_refuted :
    ∃ tr, refuteBusinessThreats buggyMoeScratchSpec buggyMoeScratchSys allMoeScratchStates 6 128 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyMoeScratchSys.isInit buggyMoeScratchSys.stepRel s →
        buggyMoeScratchSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyMoeScratchSpec buggyMoeScratchSys allMoeScratchStates 6 128).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyMoeScratchSpec buggyMoeScratchSys allMoeScratchStates 6 128 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggyMoeScratchSpec buggyMoeScratchSys allMoeScratchStates 6 128 tr h⟩

/-- Fixed atomic commit-or-preserve MoE scratch step:
- On allocation failure (`reallocateFailOom`), fail closed (`none`) preserving
  the existing `(hasLiveBuf, allocatedTier)` untouched.
- On successful allocation (`reallocateOk`), drain any active pending GPU
  commit BEFORE freeing `old` and committing `(hasLiveBuf := true, allocatedTier := next)`. -/
def safeMoeScratchStep (s : MoeScratchState) (e : MoeScratchEffect) :
    Option MoeScratchState :=
  match e with
  | .enqueuePendingCommit =>
      some { s with pendingCommitActive := true }
  | .reallocateOk =>
      some { hasLiveBuf := true
             allocatedTier := s.allocatedTier + 1
             pendingCommitActive := false
             freedWhilePending := s.freedWhilePending }
  | .reallocateFailOom =>
      none

def safeMoeScratchInv (s : MoeScratchState) : Prop :=
  (s.allocatedTier > 0 → s.hasLiveBuf = true) ∧
  s.freedWhilePending = false

def safeMoeScratchSpec : BusinessSpec MoeScratchState MoeScratchEffect where
  name := "safe-moe-scratch-atomic-reallocation"
  protocol :=
    { inv := safeMoeScratchInv
      authorized := fun s e => (safeMoeScratchStep s e).isSome = true
      transition := fun s e s' => safeMoeScratchStep s e = some s'
      step_sound := by
        intro s e s' hInv _ hTrans
        rcases hInv with ⟨hLive, hNoUaf⟩
        cases e with
        | enqueuePendingCommit =>
            dsimp [safeMoeScratchStep] at hTrans
            injection hTrans with hEq; subst hEq
            exact ⟨hLive, hNoUaf⟩
        | reallocateOk =>
            dsimp [safeMoeScratchStep] at hTrans
            injection hTrans with hEq; subst hEq
            exact ⟨fun _ => rfl, hNoUaf⟩
        | reallocateFailOom =>
            dsimp [safeMoeScratchStep] at hTrans
            cases hTrans }
  threats := [moeScratchCorruptionThreat]

def safeMoeScratchMonitor : RuntimeMonitor safeMoeScratchSpec where
  decideAuth := fun s e => (safeMoeScratchStep s e).isSome
  applyStep := safeMoeScratchStep
  sound_auth := fun _ _ hG => hG
  sound_step := fun _ _ _ _ hS => hS

/-- **Certified RuntimeMonitor Theorem**: Atomic commit-or-preserve MoE scratch
reallocation guarantees valid live buffer handles and zero unsynchronized frees. -/
theorem moe_scratch_atomic_swap_monitor_sound (s0 : MoeScratchState)
    (es : List MoeScratchEffect) (hInv : safeMoeScratchSpec.protocol.inv s0) :
    safeMoeScratchSpec.protocol.inv (safeMoeScratchMonitor.enforceTrace s0 es).finalState :=
  safeMoeScratchMonitor.enforceTrace_preserves_inv s0 es hInv

/-- Three-phase `LeanPoo.Business.Governance.PivotSagaLaw` model for MoE
scratch buffer growth: pre-pivot OOM aborts preserve `visibleBuf = baselineBuf`,
while crossing the commit pivot after drain + free is irreversible. -/
structure ScratchSwapSagaState where
  phase : SagaPhase
  visibleBuf : Nat
  durableEpoch : Nat
  deriving DecidableEq, BEq, Repr

inductive ScratchSwapSagaEffect where
  | stageNewBuffer (candidateBuf : Nat)
  | abortOnAllocationFailure
  | drainAndCommitNewBuffer (committedBuf : Nat)
  | finalizeSwap
  deriving DecidableEq, BEq, Repr

def scratchSwapSagaAuth (s : ScratchSwapSagaState) (e : ScratchSwapSagaEffect) : Prop :=
  match e with
  | .stageNewBuffer _ => s.phase = .compensable
  | .abortOnAllocationFailure => s.phase = .compensable
  | .drainAndCommitNewBuffer _ => s.phase = .compensable
  | .finalizeSwap => s.phase = .pivoted

def scratchSwapSagaTrans (baseBuf : Nat) (s : ScratchSwapSagaState)
    (e : ScratchSwapSagaEffect) (s' : ScratchSwapSagaState) : Prop :=
  match e with
  | .stageNewBuffer _ =>
      s' = { phase := .compensable, visibleBuf := s.visibleBuf, durableEpoch := s.durableEpoch + 1 }
  | .abortOnAllocationFailure =>
      s' = { phase := .aborted, visibleBuf := baseBuf, durableEpoch := s.durableEpoch + 1 }
  | .drainAndCommitNewBuffer nb =>
      s' = { phase := .pivoted, visibleBuf := nb, durableEpoch := s.durableEpoch + 1 }
  | .finalizeSwap =>
      s' = { phase := .completed, visibleBuf := s.visibleBuf, durableEpoch := s.durableEpoch + 1 }

def scratchSwapSagaSpec (baseBuf : Nat) :
    BusinessSpec ScratchSwapSagaState ScratchSwapSagaEffect where
  name := "moe-scratch-reallocation-pivot-saga"
  protocol :=
    { inv := fun s => s.phase = .aborted → s.visibleBuf = baseBuf
      authorized := scratchSwapSagaAuth
      transition := scratchSwapSagaTrans baseBuf
      step_sound := by
        intro s e s' _ _ hTrans
        cases e with
        | stageNewBuffer _ =>
            dsimp only [scratchSwapSagaTrans] at hTrans; subst hTrans; intro hA; cases hA
        | abortOnAllocationFailure =>
            dsimp only [scratchSwapSagaTrans] at hTrans; subst hTrans; intro _; rfl
        | drainAndCommitNewBuffer _ =>
            dsimp only [scratchSwapSagaTrans] at hTrans; subst hTrans; intro hA; cases hA
        | finalizeSwap =>
            dsimp only [scratchSwapSagaTrans] at hTrans; subst hTrans; intro hA; cases hA }
  threats := []

theorem moe_scratch_reallocation_pivot_saga_law (baseBuf : Nat) :
    PivotSagaLaw (scratchSwapSagaSpec baseBuf)
      (fun s => s.phase)
      (fun s => s.visibleBuf)
      baseBuf
      (fun s0 s1 => s0.durableEpoch ≤ s1.durableEpoch)
      (fun s => s.phase.isPostPivot = true) where
  hist_refl := fun _ => Nat.le_refl _
  hist_trans := fun h1 h2 => Nat.le_trans h1 h2
  history_monotone := by
    intro s e s' _ _ hTrans
    change scratchSwapSagaTrans baseBuf s e s' at hTrans
    cases e <;> (dsimp only [scratchSwapSagaTrans] at hTrans; subst hTrans; exact Nat.le_succ _)
  pivot_irreversible := by
    intro s e s' _ hAuth hTrans hPost
    change scratchSwapSagaAuth s e at hAuth
    change scratchSwapSagaTrans baseBuf s e s' at hTrans
    cases e with
    | stageNewBuffer _ =>
        dsimp only [scratchSwapSagaAuth] at hAuth; rw [hAuth] at hPost; cases hPost
    | abortOnAllocationFailure =>
        dsimp only [scratchSwapSagaAuth] at hAuth; rw [hAuth] at hPost; cases hPost
    | drainAndCommitNewBuffer _ =>
        dsimp only [scratchSwapSagaAuth] at hAuth; rw [hAuth] at hPost; cases hPost
    | finalizeSwap =>
        dsimp only [scratchSwapSagaTrans] at hTrans; subst hTrans; rfl
  completed_terminal := by
    intro s e s' _ hAuth _ hComp
    change scratchSwapSagaAuth s e at hAuth
    cases e <;> (dsimp only [scratchSwapSagaAuth] at hAuth; rw [hComp] at hAuth; cases hAuth)
  aborted_terminal := by
    intro s e s' _ hAuth _ hAb
    change scratchSwapSagaAuth s e at hAuth
    cases e <;> (dsimp only [scratchSwapSagaAuth] at hAuth; rw [hAb] at hAuth; cases hAuth)
  postPivot_implies_committed := fun _ _ h => h
  committed_persists := by
    intro s e s' _ hAuth hTrans hComm
    change scratchSwapSagaAuth s e at hAuth
    change scratchSwapSagaTrans baseBuf s e s' at hTrans
    cases e with
    | stageNewBuffer _ =>
        dsimp only [scratchSwapSagaAuth] at hAuth; rw [hAuth] at hComm; cases hComm
    | abortOnAllocationFailure =>
        dsimp only [scratchSwapSagaAuth] at hAuth; rw [hAuth] at hComm; cases hComm
    | drainAndCommitNewBuffer _ =>
        dsimp only [scratchSwapSagaAuth] at hAuth; rw [hAuth] at hComm; cases hComm
    | finalizeSwap =>
        dsimp only [scratchSwapSagaTrans] at hTrans; subst hTrans; rfl
  aborted_restores_baseline := fun _ hInv hAb => hInv hAb

/-! ## Section 3: Entropy-Weighted Layer Quota Positivity & Conservation -/

/-- Two-layer entropy quota rebalance proposal mirroring
`std/lease/entropy-weighted-layer-quota.ss` (`%elq-rebalance-admissible?`). -/
structure EntropyQuotaState where
  cap0 : Int
  cap1 : Int
  stride0 : Int
  stride1 : Int
  budgetBytes : Int
  admitted : Bool
  deriving DecidableEq, BEq, Repr

inductive EntropyQuotaEffect where
  | proposeBalanced
  | proposeNegativeCapSmuggle
  deriving DecidableEq, BEq, Repr

def allEntropyQuotaEffects : List EntropyQuotaEffect :=
  [.proposeBalanced, .proposeNegativeCapSmuggle]

def entropyQuotaWiredBytes (c0 c1 st0 st1 : Int) : Int :=
  c0 * st0 + c1 * st1

/-- Pre-fix buggy `%elq-rebalance-admissible?`: checked aggregate wired bytes
`<= budget` without verifying per-layer `cap >= 1` or `stride > 0`. -/
def buggyEntropyQuotaStep (_s : EntropyQuotaState) (e : EntropyQuotaEffect) :
    Option EntropyQuotaState :=
  match e with
  | .proposeBalanced =>
      let ok := decide (entropyQuotaWiredBytes 16 16 100 100 ≤ 4000)
      some { cap0 := 16, cap1 := 16, stride0 := 100, stride1 := 100,
             budgetBytes := 4000, admitted := ok }
  | .proposeNegativeCapSmuggle =>
      let ok := decide (entropyQuotaWiredBytes (-100) 120 100 100 ≤ 4000)
      some { cap0 := -100, cap1 := 120, stride0 := 100, stride1 := 100,
             budgetBytes := 4000, admitted := ok }

def entropyQuotaInit : EntropyQuotaState :=
  { cap0 := 16, cap1 := 16, stride0 := 100, stride1 := 100, budgetBytes := 4000, admitted := true }

def allEntropyQuotaStates : List EntropyQuotaState :=
  [ entropyQuotaInit,
    { cap0 := 16, cap1 := 16, stride0 := 100, stride1 := 100, budgetBytes := 4000, admitted := false },
    { cap0 := -100, cap1 := 120, stride0 := 100, stride1 := 100, budgetBytes := 4000, admitted := true },
    { cap0 := -100, cap1 := 120, stride0 := 100, stride1 := 100, budgetBytes := 4000, admitted := false } ]

def entropyQuotaSmugglingThreat : ThreatGoal EntropyQuotaState :=
  threat_query "entropy-quota-negative-cap-wired-byte-smuggling" (s : EntropyQuotaState)
    severity: "critical"
    ?- (s.admitted && (decide (s.cap0 < 1) || decide (s.cap1 < 1) || decide (s.stride0 ≤ 0) || decide (s.stride1 ≤ 0)))

def buggyEntropyQuotaSpec : BusinessSpec EntropyQuotaState EntropyQuotaEffect where
  name := "buggy-entropy-quota-rebalance-gate"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyEntropyQuotaStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [entropyQuotaSmugglingThreat]

def buggyEntropyQuotaSys : BackwardSystem EntropyQuotaState EntropyQuotaEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == entropyQuotaInit)
    allEntropyQuotaStates
    (forwardEdges allEntropyQuotaEffects buggyEntropyQuotaStep)

/-- **Constructive Refutation #3 (`refuteBusinessThreats_disproves_safety`)**:
Proposing `(cap0 = -100, cap1 = 120)` yields wired bytes `2000 <= 4000`, so the
pre-fix rebalance gate admits a starved negative-capacity layer `0` paired with
an over-budget layer `1`. -/
theorem entropy_quota_negative_cap_smuggling_refuted :
    ∃ tr, refuteBusinessThreats buggyEntropyQuotaSpec buggyEntropyQuotaSys allEntropyQuotaStates 4 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyEntropyQuotaSys.isInit buggyEntropyQuotaSys.stepRel s →
        buggyEntropyQuotaSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyEntropyQuotaSpec buggyEntropyQuotaSys allEntropyQuotaStates 4 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyEntropyQuotaSpec buggyEntropyQuotaSys allEntropyQuotaStates 4 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggyEntropyQuotaSpec buggyEntropyQuotaSys allEntropyQuotaStates 4 64 tr h⟩

/-- Fixed strict-positivity rebalance admission step over arbitrary integer
proposals. -/
inductive GeneralEntropyQuotaEffect where
  | proposeRebalance (c0 c1 st0 st1 budget : Int)
  deriving DecidableEq, BEq, Repr

def safeEntropyQuotaStep (_s : EntropyQuotaState) (e : GeneralEntropyQuotaEffect) :
    Option EntropyQuotaState :=
  match e with
  | .proposeRebalance c0 c1 st0 st1 budget =>
      let ok := decide (c0 ≥ 1) && decide (c1 ≥ 1) &&
                decide (st0 > 0) && decide (st1 > 0) &&
                decide (budget ≥ 0) &&
                decide (entropyQuotaWiredBytes c0 c1 st0 st1 ≤ budget)
      some { cap0 := c0, cap1 := c1, stride0 := st0, stride1 := st1,
             budgetBytes := budget, admitted := ok }

def safeEntropyQuotaInv (s : EntropyQuotaState) : Prop :=
  s.admitted = true →
    s.cap0 ≥ 1 ∧ s.cap1 ≥ 1 ∧
    s.stride0 > 0 ∧ s.stride1 > 0 ∧
    s.budgetBytes ≥ 0 ∧
    entropyQuotaWiredBytes s.cap0 s.cap1 s.stride0 s.stride1 ≤ s.budgetBytes

def safeEntropyQuotaSpec : BusinessSpec EntropyQuotaState GeneralEntropyQuotaEffect where
  name := "safe-entropy-quota-strict-positivity"
  protocol :=
    { inv := safeEntropyQuotaInv
      authorized := fun s e => (safeEntropyQuotaStep s e).isSome = true
      transition := fun s e s' => safeEntropyQuotaStep s e = some s'
      step_sound := by
        intro s e s' _ _ hTrans
        cases e with
        | proposeRebalance c0 c1 st0 st1 budget =>
            dsimp [safeEntropyQuotaStep] at hTrans
            injection hTrans with hEq; subst hEq
            intro hAdm
            simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
            rcases hAdm with ⟨⟨⟨⟨⟨hC0, hC1⟩, hS0⟩, hS1⟩, hBud⟩, hWire⟩
            exact ⟨hC0, hC1, hS0, hS1, hBud, hWire⟩ }
  threats := [entropyQuotaSmugglingThreat]

def safeEntropyQuotaMonitor : RuntimeMonitor safeEntropyQuotaSpec where
  decideAuth := fun s e => (safeEntropyQuotaStep s e).isSome
  applyStep := safeEntropyQuotaStep
  sound_auth := fun _ _ hG => hG
  sound_step := fun _ _ _ _ hS => hS

/-- **Certified RuntimeMonitor Theorem**: Every enforced trace over the strict
positivity entropy-quota gate preserves per-layer liveness (`cap >= 1`),
positive strides (`stride > 0`), and wired-byte budget conservation. -/
theorem entropy_quota_strict_positive_monitor_sound (s0 : EntropyQuotaState)
    (es : List GeneralEntropyQuotaEffect) (hInv : safeEntropyQuotaSpec.protocol.inv s0) :
    safeEntropyQuotaSpec.protocol.inv (safeEntropyQuotaMonitor.enforceTrace s0 es).finalState :=
  safeEntropyQuotaMonitor.enforceTrace_preserves_inv s0 es hInv

/-- **Shrink-Before-Grow Midpoint Conservation Theorem**:
Under strictly positive strides (`st0 > 0, st1 > 0`) and valid positive caps,
the shrink-before-grow midpoint `mid[l] = min(old[l], new[l])` satisfies
`mid[l] >= 1` and `wired(mid) <= min(wired(old), wired(new)) <= budget`. -/
theorem shrink_mid_caps_positive_and_conserved
    (o0 o1 n0 n1 st0 st1 budget : Int)
    (ho0 : o0 ≥ 1) (ho1 : o1 ≥ 1) (hn0 : n0 ≥ 1) (hn1 : n1 ≥ 1)
    (hs0 : st0 > 0) (hs1 : st1 > 0)
    (hOldB : entropyQuotaWiredBytes o0 o1 st0 st1 ≤ budget)
    (_hNewB : entropyQuotaWiredBytes n0 n1 st0 st1 ≤ budget) :
    min o0 n0 ≥ 1 ∧ min o1 n1 ≥ 1 ∧
    entropyQuotaWiredBytes (min o0 n0) (min o1 n1) st0 st1 ≤ min (entropyQuotaWiredBytes o0 o1 st0 st1) (entropyQuotaWiredBytes n0 n1 st0 st1) ∧
    entropyQuotaWiredBytes (min o0 n0) (min o1 n1) st0 st1 ≤ budget := by
  have h0Old : min o0 n0 * st0 ≤ o0 * st0 := Int.mul_le_mul_of_nonneg_right (Int.min_le_left o0 n0) (by omega)
  have h1Old : min o1 n1 * st1 ≤ o1 * st1 := Int.mul_le_mul_of_nonneg_right (Int.min_le_left o1 n1) (by omega)
  have h0New : min o0 n0 * st0 ≤ n0 * st0 := Int.mul_le_mul_of_nonneg_right (Int.min_le_right o0 n0) (by omega)
  have h1New : min o1 n1 * st1 ≤ n1 * st1 := Int.mul_le_mul_of_nonneg_right (Int.min_le_right o1 n1) (by omega)
  dsimp [entropyQuotaWiredBytes] at hOldB ⊢
  refine ⟨by omega, by omega, by omega, by omega⟩

/-! ## Section 4: Dual-Channel `Std.Protocols.DispatchGuard` Coherence -/

/-- Dual-channel tracked residency generic dispatch state mirroring
`execution-residency-governor.ss` and `dispatch-residency-governor.ss`. -/
structure ResidencyDispatchGuardState where
  baseObjRev : Nat
  liveObjRev : Nat
  baseTrackedEpoch : Nat
  liveTrackedEpoch : Nat
  staleBypassExecuted : Bool
  deriving DecidableEq, BEq, Repr

inductive ResidencyDispatchGuardEffect where
  | bumpTrackedProtocolEpoch
  | bumpRawObjectRevision
  | invokeGuardedDispatch
  deriving DecidableEq, BEq, Repr

def allResidencyDispatchEffects : List ResidencyDispatchGuardEffect :=
  [.bumpTrackedProtocolEpoch, .bumpRawObjectRevision, .invokeGuardedDispatch]

/-- Pre-fix single-channel guard: checked only `liveObjRev == baseObjRev`
and ignored `liveTrackedEpoch != baseTrackedEpoch`. -/
def buggySingleChannelDispatchStep (s : ResidencyDispatchGuardState)
    (e : ResidencyDispatchGuardEffect) : Option ResidencyDispatchGuardState :=
  match e with
  | .bumpTrackedProtocolEpoch =>
      if s.liveTrackedEpoch < 2 then
        some { s with liveTrackedEpoch := s.liveTrackedEpoch + 1 }
      else none
  | .bumpRawObjectRevision =>
      if s.liveObjRev < 2 then
        some { s with liveObjRev := s.liveObjRev + 1 }
      else none
  | .invokeGuardedDispatch =>
      let tookCached := decide (s.liveObjRev = s.baseObjRev)
      let stale := tookCached && decide (s.liveTrackedEpoch ≠ s.baseTrackedEpoch)
      some { s with staleBypassExecuted := s.staleBypassExecuted || stale }

def residencyDispatchInit : ResidencyDispatchGuardState :=
  { baseObjRev := 1, liveObjRev := 1, baseTrackedEpoch := 1, liveTrackedEpoch := 1,
    staleBypassExecuted := false }

def allResidencyDispatchStates : List ResidencyDispatchGuardState :=
  (List.range 3).flatMap fun lr =>
    (List.range 3).flatMap fun le =>
      [false, true].map fun stale =>
        { baseObjRev := 1, liveObjRev := lr, baseTrackedEpoch := 1, liveTrackedEpoch := le,
          staleBypassExecuted := stale }

def singleChannelBypassThreat : ThreatGoal ResidencyDispatchGuardState :=
  threat_query "single-channel-generation-guard-tracked-bypass" (s : ResidencyDispatchGuardState)
    severity: "critical"
    ?- s.staleBypassExecuted

def buggySingleChannelDispatchSpec :
    BusinessSpec ResidencyDispatchGuardState ResidencyDispatchGuardEffect where
  name := "buggy-single-channel-residency-dispatch-guard"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggySingleChannelDispatchStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [singleChannelBypassThreat]

def buggySingleChannelDispatchSys :
    BackwardSystem ResidencyDispatchGuardState ResidencyDispatchGuardEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == residencyDispatchInit)
    allResidencyDispatchStates
    (forwardEdges allResidencyDispatchEffects buggySingleChannelDispatchStep)

/-- **Constructive Refutation #4 (`refuteBusinessThreats_disproves_safety`)**:
Bumping the tracked protocol epoch and invoking guarded dispatch executes a
stale cached branch under the single-channel predicate. -/
theorem single_channel_generation_guard_tracked_bypass_refuted :
    ∃ tr, refuteBusinessThreats buggySingleChannelDispatchSpec buggySingleChannelDispatchSys allResidencyDispatchStates 6 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggySingleChannelDispatchSys.isInit buggySingleChannelDispatchSys.stepRel s →
        buggySingleChannelDispatchSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggySingleChannelDispatchSpec buggySingleChannelDispatchSys allResidencyDispatchStates 6 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggySingleChannelDispatchSpec buggySingleChannelDispatchSys allResidencyDispatchStates 6 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggySingleChannelDispatchSpec buggySingleChannelDispatchSys allResidencyDispatchStates 6 64 tr h⟩

/-- Fixed dual-channel `Std.Protocols.DispatchGuard` step: takes the cached
direct branch ONLY when BOTH `liveObjRev = baseObjRev` AND
`liveTrackedEpoch = baseTrackedEpoch`. -/
def safeDualChannelDispatchStep (s : ResidencyDispatchGuardState)
    (e : ResidencyDispatchGuardEffect) : Option ResidencyDispatchGuardState :=
  match e with
  | .bumpTrackedProtocolEpoch =>
      some { s with liveTrackedEpoch := s.liveTrackedEpoch + 1 }
  | .bumpRawObjectRevision =>
      some { s with liveObjRev := s.liveObjRev + 1 }
  | .invokeGuardedDispatch =>
      let coherent := decide (s.liveObjRev = s.baseObjRev) &&
                      decide (s.liveTrackedEpoch = s.baseTrackedEpoch)
      let stale := coherent &&
                   (decide (s.liveObjRev ≠ s.baseObjRev) ||
                    decide (s.liveTrackedEpoch ≠ s.baseTrackedEpoch))
      some { s with staleBypassExecuted := s.staleBypassExecuted || stale }

def safeDualChannelDispatchSpec :
    BusinessSpec ResidencyDispatchGuardState ResidencyDispatchGuardEffect where
  name := "safe-dual-channel-residency-dispatch-guard"
  protocol :=
    { inv := fun s => s.staleBypassExecuted = false
      authorized := fun s e => (safeDualChannelDispatchStep s e).isSome = true
      transition := fun s e s' => safeDualChannelDispatchStep s e = some s'
      step_sound := by
        intro s e s' hInv _ hTrans
        cases e with
        | bumpTrackedProtocolEpoch =>
            dsimp [safeDualChannelDispatchStep] at hTrans
            injection hTrans with hEq; subst hEq; exact hInv
        | bumpRawObjectRevision =>
            dsimp [safeDualChannelDispatchStep] at hTrans
            injection hTrans with hEq; subst hEq; exact hInv
        | invokeGuardedDispatch =>
            dsimp [safeDualChannelDispatchStep] at hTrans
            injection hTrans with hEq; subst hEq
            by_cases hR : s.liveObjRev = s.baseObjRev <;>
            by_cases hE : s.liveTrackedEpoch = s.baseTrackedEpoch <;>
            simp [hR, hE, hInv] }
  threats := [singleChannelBypassThreat]

def safeDualChannelDispatchMonitor : RuntimeMonitor safeDualChannelDispatchSpec where
  decideAuth := fun s e => (safeDualChannelDispatchStep s e).isSome
  applyStep := safeDualChannelDispatchStep
  sound_auth := fun _ _ hG => hG
  sound_step := fun _ _ _ _ hS => hS

/-- **Certified RuntimeMonitor Theorem**: Dual-channel `(objectRevision,
trackedEpoch)` dispatch guards guarantee zero stale overrides across arbitrary
tracked and raw `.defmethod` mutations. -/
theorem dual_channel_residency_guard_monitor_sound (s0 : ResidencyDispatchGuardState)
    (es : List ResidencyDispatchGuardEffect) (hInv : safeDualChannelDispatchSpec.protocol.inv s0) :
    safeDualChannelDispatchSpec.protocol.inv (safeDualChannelDispatchMonitor.enforceTrace s0 es).finalState :=
  safeDualChannelDispatchMonitor.enforceTrace_preserves_inv s0 es hInv

/-- Dual-channel `Std.Protocols.DispatchGuard` runtime-cache dispatcher aligned
with `LeanPoo.Proof.Gerbil.RuntimeCacheAlignment`. -/
def dualChannelGuardedDispatch {α : Type}
    (isCanonicalReceiver : Bool)
    (liveObjRev baseObjRev liveTrackedEpoch baseTrackedEpoch : Nat)
    (cached : LeanPoo.Proof.Gerbil.RuntimeCacheAlignment.WeakLookup α)
    (fullClosFallback : α) : α :=
  if isCanonicalReceiver && (liveObjRev == baseObjRev) && (liveTrackedEpoch == baseTrackedEpoch) then
    LeanPoo.Proof.Gerbil.RuntimeCacheAlignment.internWeakShape cached fullClosFallback
  else
    fullClosFallback

theorem residency_dispatch_guard_runtime_cache_alignment
    {α : Type} (isCanonicalReceiver : Bool)
    (liveObjRev baseObjRev liveTrackedEpoch baseTrackedEpoch : Nat)
    (cached : LeanPoo.Proof.Gerbil.RuntimeCacheAlignment.WeakLookup α)
    (fullClosFallback : α) :
    (isCanonicalReceiver = false →
      dualChannelGuardedDispatch isCanonicalReceiver liveObjRev baseObjRev
        liveTrackedEpoch baseTrackedEpoch cached fullClosFallback = fullClosFallback) ∧
    (liveObjRev ≠ baseObjRev →
      dualChannelGuardedDispatch isCanonicalReceiver liveObjRev baseObjRev
        liveTrackedEpoch baseTrackedEpoch cached fullClosFallback = fullClosFallback) ∧
    (liveTrackedEpoch ≠ baseTrackedEpoch →
      dualChannelGuardedDispatch isCanonicalReceiver liveObjRev baseObjRev
        liveTrackedEpoch baseTrackedEpoch cached fullClosFallback = fullClosFallback) ∧
    (dualChannelGuardedDispatch isCanonicalReceiver liveObjRev baseObjRev
        liveTrackedEpoch baseTrackedEpoch .deletedSentinel fullClosFallback = fullClosFallback) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro hC; simp [dualChannelGuardedDispatch, hC]
  · intro hNe
    have hBeq : (liveObjRev == baseObjRev) = false := beq_false_of_ne hNe
    simp [dualChannelGuardedDispatch, hBeq]
  · intro hNe
    have hBeq : (liveTrackedEpoch == baseTrackedEpoch) = false := beq_false_of_ne hNe
    simp [dualChannelGuardedDispatch, hBeq]
  · by_cases hCond : (isCanonicalReceiver && (liveObjRev == baseObjRev) && (liveTrackedEpoch == baseTrackedEpoch)) = true
    · simp [dualChannelGuardedDispatch, hCond,
        LeanPoo.Proof.Gerbil.RuntimeCacheAlignment.internWeakShape_deleted_rebuilds]
    · simp [dualChannelGuardedDispatch, hCond]

/-! ## Section 5: Cross-Subsystem Product Composition & Bilateral Non-Interference -/

abbrev jointHandlePoolAndScratchSpec :
    BusinessSpec (HandlePoolSlotState × MoeScratchState)
      (HandlePoolEffect ⊕ MoeScratchEffect) :=
  safeHandlePoolSpec.product safeMoeScratchSpec

/-- **Joint Product Trace Soundness**: Any authorized trace of the composed
`safeHandlePoolSpec.product safeMoeScratchSpec` preserves BOTH generational
handle-pool live-sentinel uniqueness and MoE scratch atomic reallocation safety. -/
theorem joint_handle_pool_and_scratch_saga_product_trace_sound
    {s0 s1 : HandlePoolSlotState × MoeScratchState}
    {tr : List (HandlePoolEffect ⊕ MoeScratchEffect)}
    (hInv0 : safeHandlePoolInv s0.1 ∧ safeMoeScratchInv s0.2)
    (hTr : AuthorizedTrace jointHandlePoolAndScratchSpec.protocol.toEffectSystem s0 tr s1) :
    safeHandlePoolInv s1.1 ∧ safeMoeScratchInv s1.2 :=
  safeHandlePoolSpec.product_trace_sound safeMoeScratchSpec hInv0 hTr

/-- **Bilateral Non-Interference (Handle pool invariant under MoE scratch steps)**:
MoE scratch buffer growth/abort never mutates generational handle-pool slots. -/
theorem joint_handle_pool_noninterference_from_scratch :
    SliceNonInterference (safeHandlePoolSpec.product safeMoeScratchSpec) Prod.fst
      (fun e => match e with | .inr _ => True | .inl _ => False) := by
  intro s0 tr s1 hTr hOnly
  exact safeHandlePoolSpec.product_nonInterference_left safeMoeScratchSpec
    s0 tr s1 hTr (fun e he => by have h := hOnly e he; cases e <;> exact h)

/-- **Bilateral Non-Interference (MoE scratch invariant under Handle pool steps)**:
Handle-pool acquire/release transitions never mutate MoE scratch buffer state. -/
theorem joint_scratch_noninterference_from_handle_pool :
    SliceNonInterference (safeHandlePoolSpec.product safeMoeScratchSpec) Prod.snd
      (fun e => match e with | .inl _ => True | .inr _ => False) := by
  intro s0 tr s1 hTr hOnly
  exact safeHandlePoolSpec.product_nonInterference_right safeMoeScratchSpec
    s0 tr s1 hTr (fun e he => by have h := hOnly e he; cases e <;> exact h)

/-- **Zero Active Threats on Joint Safe States**: Every state satisfying the
joint product invariant triggers zero critical/high threats across both
subsystems. -/
theorem joint_handle_pool_and_scratch_saga_zero_threats_on_safe_states
    (s : HandlePoolSlotState × MoeScratchState)
    (hInv : safeHandlePoolInv s.1 ∧ safeMoeScratchInv s.2) :
    jointHandlePoolAndScratchSpec.anyThreatActive s = false := by
  rcases s with ⟨⟨live, sg, gg, fc⟩, ⟨hbuf, tier, pend, uaf⟩⟩
  rcases hInv with ⟨⟨hFc, hLive, hFree⟩, ⟨hTierLive, hNoUaf⟩⟩
  dsimp at hFc hLive hFree hTierLive hNoUaf
  subst hNoUaf
  have hNotGt1 : decide (fc > 1) = false := by simp; omega
  have hFreeOk : (!live && decide (sg > 0)) = false := by
    cases live with
    | true => simp
    | false =>
        have hZero := hFree rfl
        simp [hZero]
  have hScratchOk : (decide (tier > 0) && !hbuf) = false := by
    by_cases hT : tier > 0
    · have hB := hTierLive hT
      simp [hT, hB]
    · simp [hT]
  simp [jointHandlePoolAndScratchSpec, BusinessSpec.product, BusinessSpec.anyThreatActive,
    safeHandlePoolSpec, safeMoeScratchSpec, handlePoolDuplicateFreeThreat,
    moeScratchCorruptionThreat, hNotGt1, hFreeOk, hScratchOk]

end BeyondTransformerEdvm.HandlePoolLivenessScratchSagaAndEntropyQuotaLaw
