import LeanPoo.Object.MOP
import LeanPoo.Object.CodeBoundMOP
import LeanPoo.Business.Interface
import LeanPoo.Business.Combinators
import LeanPoo.Business.Syntax
import LeanPoo.Business.Projection
import LeanPoo.Business.Monitor
import LeanPoo.Proof.Gerbil.RuntimeCacheAlignment

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Refutation & Certified Runtime-Monitor Constitution for Kontinuum
Async Double-Buffered Ticket Watermarks, GPU Resource Ownership & Step-0
Single-CB Fusion, and Generation-Checked `O(1)` CLOS-MOP Dispatch Caching
(`dev/proofs/lean/BeyondTransformerEdvm/ResidencyLifecycleCacheAndStep0RefutationLaw.lean`).

Built directly on `LeanPoo` REV `a8cd4be` (`LeanPoo.Object.{MOP, CodeBoundMOP}`,
`LeanPoo.Business.*`, and `LeanPoo.Proof.Gerbil.RuntimeCacheAlignment`):

  1. **Async Ticket Watermark vs Non-Quiescent Release**:
     Constructively disproves (`refuteBusinessThreats_disproves_safety`) BOTH
     naive in-loop `gpu-prog-release-tickets!` while `inFlight > 0` (use-after-release)
     AND unbounded async chunk submission (`oopp-run-prefill-chunks-async!`,
     `device-reconcile-canonical-span!`) without watermark quiescence, then proves
     via `business_refine` + `RuntimeMonitor.enforceTrace_preserves_inv` that the
     Quiescent Watermark Monitor preserves `uafHappened = false ∧ overflowHappened = false ∧ unreleased ≤ 2`.
  2. **GPU Cone Ownership Conservation, Post-Close Safety & Step-0 Single-CB Fusion**:
     Constructively disproves (`refuteBusinessThreats_disproves_safety`) BOTH
     re-forking an occupied `cone-id` in `quaternary-gpu-fork-cone!` without freeing
     its 2 prior `MTLBuffer`s (`leakedBufs > 0`) AND dispatching GPU tapes after
     `close!` (`uafHappened = true`), then proves the abort-before-overwrite +
     fail-closed `closed?` `RuntimeMonitor` preserves `leakedBufs = 0 ∧ uafHappened = false`.
     Additionally proves `step0_eff_anchor_eq_two_cb` certifying that in-kernel
     `eff_anchor` in `mg_latent_bellman_loop_gate` is algebraically identical to the
     legacy 2-CB step-0 host round-trip while fusing Step 0 into 1 Command Buffer.
  3. **Unversioned Fast-Path Stale-Bypass vs Generation-Checked CLOS-MOP Caching**:
     Constructively disproves (`refuteBusinessThreats_disproves_safety`) unversioned
     `(eq? policy Default.)` fast paths (`banked-gdn-pool.ss`) that bypass runtime
     CLOS `:around` methods after `clos-generic-generation` increments, then proves
     both the `RuntimeMonitor` zero-stale-bypass law and `RuntimeCacheAlignment`
     fallback soundness for generation-checked `O(1)` dispatch.

Zero `sorry`, zero axioms, zero `native_decide`, zero SMT in the proof TCB.
-/

namespace BeyondTransformerEdvm.ResidencyLifecycleCacheAndStep0RefutationLaw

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
  actions.filterMap fun a => (step s a).map fun s' => (a, s')

/-! ## Section 1: Async Ticket Watermark vs Premature Non-Quiescent Release -/

/-- State of a double-buffered async GPU ticket pipeline
(`oopp-run-prefill-chunks-async!` / `device-reconcile-canonical-span!`) with
ticket-window watermark `cap = 2`. -/
structure AsyncPipelineState where
  inFlight : Nat
  unreleased : Nat
  uafHappened : Bool
  overflowHappened : Bool
  deriving DecidableEq, Repr

inductive AsyncPipelineEffect where
  | submitChunk
  | waitInFlight
  | releaseAllTickets
  deriving DecidableEq, Repr

def asyncPipelineActions : List AsyncPipelineEffect :=
  [.submitChunk, .waitInFlight, .releaseAllTickets]

def asyncPipelineStep (s : AsyncPipelineState) (e : AsyncPipelineEffect) :
    Option AsyncPipelineState :=
  match e with
  | .submitChunk =>
      if s.unreleased ≥ 3 then none
      else
        let nextUnrel := s.unreleased + 1
        some { s with
          inFlight := 1
          unreleased := nextUnrel
          overflowHappened := s.overflowHappened || decide (nextUnrel > 2) }
  | .waitInFlight =>
      if s.inFlight = 0 then none
      else some { s with inFlight := 0 }
  | .releaseAllTickets =>
      if s.inFlight > 0 then
        some { s with uafHappened := true, unreleased := 0 }
      else
        some { s with unreleased := 0 }

def asyncWatermarkInit : AsyncPipelineState :=
  { inFlight := 0, unreleased := 0, uafHappened := false, overflowHappened := false }

def allAsyncPipelineStates : List AsyncPipelineState :=
  (List.range 2).flatMap fun inf =>
    (List.range 4).flatMap fun unr =>
      [false, true].flatMap fun uaf =>
        [false, true].map fun ovf =>
          { inFlight := inf, unreleased := unr, uafHappened := uaf, overflowHappened := ovf }

def nonQuiescentTicketUafThreat : ThreatGoal AsyncPipelineState :=
  threat_query "non-quiescent-ticket-uaf" (s : AsyncPipelineState)
    severity: "critical"
    ?- s.uafHappened

def unboundedTicketOverflowThreat : ThreatGoal AsyncPipelineState :=
  threat_query "unbounded-async-ticket-overflow" (s : AsyncPipelineState)
    severity: "critical"
    ?- s.overflowHappened

def buggyAsyncPipelineUafSpec : BusinessSpec AsyncPipelineState AsyncPipelineEffect where
  name := "buggy-async-ticket-uaf"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => asyncPipelineStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [nonQuiescentTicketUafThreat]

def buggyAsyncPipelineOverflowSpec : BusinessSpec AsyncPipelineState AsyncPipelineEffect where
  name := "buggy-async-ticket-overflow"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => asyncPipelineStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [unboundedTicketOverflowThreat]

def buggyAsyncPipelineSys : BackwardSystem AsyncPipelineState AsyncPipelineEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == asyncWatermarkInit)
    allAsyncPipelineStates
    (forwardEdges asyncPipelineActions asyncPipelineStep)

/-- **Constructive Refutation (Non-Quiescent Release)**: Naive per-chunk
`gpu-prog-release-tickets!` while `inFlight > 0` reaches `uafHappened = true`. -/
theorem async_naive_inloop_release_refuted :
    ∃ tr, refuteBusinessThreats buggyAsyncPipelineUafSpec buggyAsyncPipelineSys allAsyncPipelineStates 6 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyAsyncPipelineSys.isInit buggyAsyncPipelineSys.stepRel s →
        buggyAsyncPipelineUafSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyAsyncPipelineUafSpec buggyAsyncPipelineSys allAsyncPipelineStates 6 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyAsyncPipelineUafSpec buggyAsyncPipelineSys allAsyncPipelineStates 6 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggyAsyncPipelineUafSpec buggyAsyncPipelineSys allAsyncPipelineStates 6 64 tr h⟩

/-- **Constructive Refutation (Unbounded Ticket Retention)**: Unbounded async
chunk submission without periodic quiescent watermark drain exceeds `windowCap = 2`. -/
theorem async_unbounded_chunks_overflow_refuted :
    ∃ tr, refuteBusinessThreats buggyAsyncPipelineOverflowSpec buggyAsyncPipelineSys allAsyncPipelineStates 6 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyAsyncPipelineSys.isInit buggyAsyncPipelineSys.stepRel s →
        buggyAsyncPipelineOverflowSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyAsyncPipelineOverflowSpec buggyAsyncPipelineSys allAsyncPipelineStates 6 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyAsyncPipelineOverflowSpec buggyAsyncPipelineSys allAsyncPipelineStates 6 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggyAsyncPipelineOverflowSpec buggyAsyncPipelineSys allAsyncPipelineStates 6 64 tr h⟩

/-- Watermark-quiescent policy guard (`QuiescentWatermarkWavePolicy.`):
1. Forbids `releaseAllTickets` while `inFlight > 0` (must drain first).
2. Forbids `submitChunk` when `unreleased ≥ 2` (must quiesce + release at watermark). -/
def asyncWatermarkAdmits (s : AsyncPipelineState) (e : AsyncPipelineEffect) : Bool :=
  match e with
  | .releaseAllTickets => s.inFlight == 0
  | .submitChunk       => decide (s.unreleased < 2)
  | .waitInFlight      => true

def forbidAsyncWatermarkViolation : SealedGuard AsyncPipelineState AsyncPipelineEffect :=
  forbid_rule "quiescent-watermark-ticket-guard" (s : AsyncPipelineState) (e : AsyncPipelineEffect)
    reason: "async ticket pipelines must quiesce at watermark before releasing tickets"
    :- asyncWatermarkAdmits s e = false

def asyncWatermarkSafeInv (s : AsyncPipelineState) : Prop :=
  s.uafHappened = false ∧ s.overflowHappened = false ∧ s.unreleased ≤ 2

def safeAsyncWatermarkBaseSpec : BusinessSpec AsyncPipelineState AsyncPipelineEffect where
  name := "safe-async-watermark-pipeline"
  protocol :=
    { inv := asyncWatermarkSafeInv
      authorized := fun s e => asyncWatermarkAdmits s e = true
      transition := fun s e s' => asyncPipelineStep s e = some s'
      step_sound := by
        intro s e s' hInv hAuth hStep
        rcases hInv with ⟨hUaf, hOvf, hBound⟩
        cases e with
        | submitChunk =>
            simp only [asyncWatermarkAdmits, decide_eq_true_eq] at hAuth
            simp only [asyncPipelineStep] at hStep
            have hLt3 : ¬ s.unreleased ≥ 3 := by omega
            simp only [hLt3, ↓reduceIte, Option.some.injEq] at hStep
            subst hStep
            have hNoOvf : decide (s.unreleased + 1 > 2) = false := by
              simp only [decide_eq_false_iff_not]; omega
            refine ⟨hUaf, ?_, by dsimp; omega⟩
            simp [hOvf, hNoOvf]
        | waitInFlight =>
            simp only [asyncPipelineStep] at hStep
            by_cases hZero : s.inFlight = 0
            · simp [hZero] at hStep
            · simp only [hZero, ↓reduceIte, Option.some.injEq] at hStep
              subst hStep
              exact ⟨hUaf, hOvf, hBound⟩
        | releaseAllTickets =>
            simp only [asyncWatermarkAdmits, beq_iff_eq] at hAuth
            simp only [asyncPipelineStep, hAuth, Nat.not_lt_zero, ↓reduceIte, Option.some.injEq] at hStep
            subst hStep
            exact ⟨hUaf, hOvf, Nat.zero_le 2⟩ }
  threats := [nonQuiescentTicketUafThreat, unboundedTicketOverflowThreat]

def safeAsyncWatermarkSpec : BusinessSpec AsyncPipelineState AsyncPipelineEffect :=
  business_refine safeAsyncWatermarkBaseSpec where
    sealed_guard: forbidAsyncWatermarkViolation
    threat: nonQuiescentTicketUafThreat
    threat: unboundedTicketOverflowThreat

def asyncWatermarkRuntimeMonitor : RuntimeMonitor safeAsyncWatermarkSpec where
  decideAuth := asyncWatermarkAdmits
  applyStep := asyncPipelineStep
  sound_auth := by
    intro s e hDec
    refine ⟨hDec, ?_⟩
    simp [forbidAsyncWatermarkViolation, hDec]
  sound_step := fun _ _ _ _ hStep => hStep

/-- **Certified Watermark Monitor**: Enforcing `asyncWatermarkRuntimeMonitor`
preserves `uafHappened = false ∧ overflowHappened = false ∧ unreleased ≤ 2`
for EVERY unbounded trace of async chunks, drains, and releases. -/
theorem async_watermark_monitor_preserves_quiescence_and_bound
    (events : List AsyncPipelineEffect) :
    asyncWatermarkSafeInv (asyncWatermarkRuntimeMonitor.enforceTrace asyncWatermarkInit events).finalState :=
  asyncWatermarkRuntimeMonitor.enforceTrace_preserves_inv asyncWatermarkInit events ⟨rfl, rfl, Nat.zero_le 2⟩

/-! ## Section 2: GPU Resource Ownership Conservation & Step-0 Single-CB Fusion -/

/-- Ownership state of a GPU cone table slot (`quaternary-gpu-manifold`) and
context close lifecycle (`latent-depth-loop-gpu-ctx` / `quaternary-gpu-manifold`). -/
structure ManifoldLifecycleState where
  slotOccupied : Bool
  leakedBufs : Nat
  closed : Bool
  uafHappened : Bool
  deriving DecidableEq, Repr

inductive ManifoldEffect where
  | forkCone
  | abortCone
  | dispatchGpu
  | closeManifold
  deriving DecidableEq, Repr

def manifoldActions : List ManifoldEffect :=
  [.forkCone, .abortCone, .dispatchGpu, .closeManifold]

def buggyManifoldStep (s : ManifoldLifecycleState) (e : ManifoldEffect) :
    Option ManifoldLifecycleState :=
  match e with
  | .forkCone =>
      if s.closed then
        some { s with uafHappened := true }
      else if s.slotOccupied then
        if s.leakedBufs ≥ 2 then none
        else some { s with leakedBufs := s.leakedBufs + 2 }
      else
        some { s with slotOccupied := true }
  | .abortCone =>
      if s.closed then
        some { s with uafHappened := true }
      else
        some { s with slotOccupied := false }
  | .dispatchGpu =>
      if s.closed then
        some { s with uafHappened := true }
      else
        some s
  | .closeManifold =>
      some { s with closed := true, slotOccupied := false }

def gpuLifecycleInit : ManifoldLifecycleState :=
  { slotOccupied := false, leakedBufs := 0, closed := false, uafHappened := false }

def allManifoldLifecycleStates : List ManifoldLifecycleState :=
  [false, true].flatMap fun occ =>
    [0, 2].flatMap fun lk =>
      [false, true].flatMap fun cl =>
        [false, true].map fun uaf =>
          { slotOccupied := occ, leakedBufs := lk, closed := cl, uafHappened := uaf }

def coneOverwriteLeakThreat : ThreatGoal ManifoldLifecycleState :=
  threat_query "cone-overwrite-mtlbuffer-leak" (s : ManifoldLifecycleState)
    severity: "critical"
    ?- decide (s.leakedBufs > 0)

def postCloseGpuUafThreat : ThreatGoal ManifoldLifecycleState :=
  threat_query "post-close-gpu-uaf" (s : ManifoldLifecycleState)
    severity: "critical"
    ?- s.uafHappened

def buggyConeLeakSpec : BusinessSpec ManifoldLifecycleState ManifoldEffect where
  name := "buggy-quaternary-overwrite-leak"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyManifoldStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [coneOverwriteLeakThreat]

def buggyPostCloseUafSpec : BusinessSpec ManifoldLifecycleState ManifoldEffect where
  name := "buggy-manifold-post-close-uaf"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyManifoldStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [postCloseGpuUafThreat]

def buggyManifoldLifecycleSys : BackwardSystem ManifoldLifecycleState ManifoldEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == gpuLifecycleInit)
    allManifoldLifecycleStates
    (forwardEdges manifoldActions buggyManifoldStep)

/-- **Constructive Refutation (Cone Overwrite Leak)**: Re-forking an occupied
`cone-id` in `quaternary-gpu-fork-cone!` without aborting the displaced cone
leaks 2 live `MTLBuffer`s (`leakedBufs > 0`). -/
theorem gpu_cone_overwrite_leak_refuted :
    ∃ tr, refuteBusinessThreats buggyConeLeakSpec buggyManifoldLifecycleSys allManifoldLifecycleStates 6 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyManifoldLifecycleSys.isInit buggyManifoldLifecycleSys.stepRel s →
        buggyConeLeakSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyConeLeakSpec buggyManifoldLifecycleSys allManifoldLifecycleStates 6 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyConeLeakSpec buggyManifoldLifecycleSys allManifoldLifecycleStates 6 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggyConeLeakSpec buggyManifoldLifecycleSys allManifoldLifecycleStates 6 64 tr h⟩

/-- **Constructive Refutation (Post-Close GPU Use-After-Free)**: Dispatching a
GPU tape on a closed `quaternary-gpu-manifold` or `latent-depth-loop-gpu-ctx`
triggers a live use-after-free GPU buffer fault (`uafHappened = true`). -/
theorem gpu_dispatch_after_close_uaf_refuted :
    ∃ tr, refuteBusinessThreats buggyPostCloseUafSpec buggyManifoldLifecycleSys allManifoldLifecycleStates 6 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyManifoldLifecycleSys.isInit buggyManifoldLifecycleSys.stepRel s →
        buggyPostCloseUafSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyPostCloseUafSpec buggyManifoldLifecycleSys allManifoldLifecycleStates 6 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyPostCloseUafSpec buggyManifoldLifecycleSys allManifoldLifecycleStates 6 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggyPostCloseUafSpec buggyManifoldLifecycleSys allManifoldLifecycleStates 6 64 tr h⟩

def gpuLifecycleAdmits (s : ManifoldLifecycleState) (e : ManifoldEffect) : Bool :=
  match e with
  | .forkCone      => (!s.closed) && (!s.slotOccupied)
  | .abortCone     => !s.closed
  | .dispatchGpu   => !s.closed
  | .closeManifold => true

def forbidGpuLifecycleViolation : SealedGuard ManifoldLifecycleState ManifoldEffect :=
  forbid_rule "abort-before-overwrite-and-fail-closed" (s : ManifoldLifecycleState) (e : ManifoldEffect)
    reason: "GPU cone slots must be aborted before re-fork and all dispatches fail closed after close!"
    :- gpuLifecycleAdmits s e = false

def gpuLifecycleSafeInv (s : ManifoldLifecycleState) : Prop :=
  s.leakedBufs = 0 ∧ s.uafHappened = false

def safeGpuLifecycleBaseSpec : BusinessSpec ManifoldLifecycleState ManifoldEffect where
  name := "safe-quaternary-and-latent-lifecycle"
  protocol :=
    { inv := gpuLifecycleSafeInv
      authorized := fun s e => gpuLifecycleAdmits s e = true
      transition := fun s e s' => buggyManifoldStep s e = some s'
      step_sound := by
        intro s e s' hInv hAuth hStep
        rcases hInv with ⟨hLeak, hUaf⟩
        cases e with
        | forkCone =>
            simp only [gpuLifecycleAdmits, Bool.and_eq_true, Bool.not_eq_true'] at hAuth
            rcases hAuth with ⟨hOpen, hFree⟩
            simp only [buggyManifoldStep, hOpen, hFree, Bool.false_eq_true, ↓reduceIte,
              Option.some.injEq] at hStep
            subst hStep
            exact ⟨hLeak, hUaf⟩
        | abortCone =>
            simp only [gpuLifecycleAdmits, Bool.not_eq_true'] at hAuth
            simp only [buggyManifoldStep, hAuth, Bool.false_eq_true, ↓reduceIte,
              Option.some.injEq] at hStep
            subst hStep
            exact ⟨hLeak, hUaf⟩
        | dispatchGpu =>
            simp only [gpuLifecycleAdmits, Bool.not_eq_true'] at hAuth
            simp only [buggyManifoldStep, hAuth, Bool.false_eq_true, ↓reduceIte,
              Option.some.injEq] at hStep
            subst hStep
            exact ⟨hLeak, hUaf⟩
        | closeManifold =>
            simp only [buggyManifoldStep, Option.some.injEq] at hStep
            subst hStep
            exact ⟨hLeak, hUaf⟩ }
  threats := [coneOverwriteLeakThreat, postCloseGpuUafThreat]

def safeGpuLifecycleSpec : BusinessSpec ManifoldLifecycleState ManifoldEffect :=
  business_refine safeGpuLifecycleBaseSpec where
    sealed_guard: forbidGpuLifecycleViolation
    threat: coneOverwriteLeakThreat
    threat: postCloseGpuUafThreat

def gpuLifecycleRuntimeMonitor : RuntimeMonitor safeGpuLifecycleSpec where
  decideAuth := gpuLifecycleAdmits
  applyStep := buggyManifoldStep
  sound_auth := by
    intro s e hDec
    refine ⟨hDec, ?_⟩
    simp [forbidGpuLifecycleViolation, hDec]
  sound_step := fun _ _ _ _ hStep => hStep

/-- **Certified Resource Ownership Monitor**: Enforcing abort-before-overwrite
and fail-closed `closed?` gating preserves `leakedBufs = 0 ∧ uafHappened = false`
for EVERY unbounded trace. -/
theorem gpu_lifecycle_monitor_preserves_zero_leak_and_uaf
    (events : List ManifoldEffect) :
    gpuLifecycleSafeInv (gpuLifecycleRuntimeMonitor.enforceTrace gpuLifecycleInit events).finalState :=
  gpuLifecycleRuntimeMonitor.enforceTrace_preserves_inv gpuLifecycleInit events ⟨rfl, rfl⟩

/-- Exact scaled-integer model of the `mg_latent_bellman_loop_gate` Mode-A
RMS sphere fallback predicate (positive ratio `maxDriftNum / maxDriftDen`). -/
def sphereFallbackVerdict (trained : Bool)
    (rmsCur rmsAnchor maxDriftNum maxDriftDen : Int) : Bool :=
  (!trained) &&
    (decide (rmsCur ≤ 0) ||
     decide (rmsCur * maxDriftDen > rmsAnchor * maxDriftNum) ||
     decide (rmsAnchor * maxDriftDen > rmsCur * maxDriftNum))

/-- In-kernel `eff_anchor` formula emitted into `mg_latent_bellman_loop_gate`
(`latent-loop-bellman-tiles.ss`) fusing Step 0 from 2 Command Buffers to 1 CB. -/
def inKernelEffAnchor (rmsAnchor rmsCur : Int) : Int :=
  if rmsAnchor > 0 then rmsAnchor
  else if rmsCur > 0 then rmsCur
  else 1

/-- **Step-0 Single-CB Exact Equivalence**:
1. At Step 0 (`rmsAnchor = 0`), in-kernel `inKernelEffAnchor 0 rmsCur` yields the
   exact same sphere-guard boolean verdict as the legacy 2-CB host round-trip
   (`hostAnchor = if rmsCur > 0 then rmsCur else 1`) for EVERY `rmsCur`, `trained`,
   and drift ratio `maxDriftNum / maxDriftDen`.
2. At every subsequent step (`rmsAnchor > 0`), `inKernelEffAnchor rmsAnchor rmsCur = rmsAnchor`. -/
theorem step0_eff_anchor_eq_two_cb (trained : Bool) (rmsCur maxDriftNum maxDriftDen : Int) :
    let hostAnchor := if rmsCur > 0 then rmsCur else 1
    sphereFallbackVerdict trained rmsCur (inKernelEffAnchor 0 rmsCur) maxDriftNum maxDriftDen =
      sphereFallbackVerdict trained rmsCur hostAnchor maxDriftNum maxDriftDen := by
  simp [inKernelEffAnchor]

theorem stepN_eff_anchor_preserves_positive (rmsAnchor rmsCur : Int) (hPos : rmsAnchor > 0) :
    inKernelEffAnchor rmsAnchor rmsCur = rmsAnchor := by
  simp [inKernelEffAnchor, hPos]

/-! ## Section 3: Unversioned Fast-Path Stale Bypass vs Generation-Checked CLOS-MOP -/

/-- State tracking a CLOS generic function's live generation (`clos-generic-generation`)
vs a cached `O(1)` fast path (`cachedGen`). -/
structure MopCacheState where
  gfGen : Nat
  cachedGen : Nat
  aroundInstalled : Bool
  staleBypass : Bool
  deriving DecidableEq, Repr

inductive MopCacheEffect where
  | installAroundOverride
  | dispatchFastPath
  | dispatchFullClos
  deriving DecidableEq, Repr

def mopCacheActions : List MopCacheEffect :=
  [.installAroundOverride, .dispatchFastPath, .dispatchFullClos]

def buggyUnversionedCacheStep (s : MopCacheState) (e : MopCacheEffect) :
    Option MopCacheState :=
  match e with
  | .installAroundOverride =>
      if s.gfGen ≥ 1 then none
      else some { s with gfGen := 1, aroundInstalled := true }
  | .dispatchFastPath =>
      -- Unversioned fast-path defect: checks only `(eq? policy Default.)` without `gfGen == cachedGen`.
      some { s with staleBypass := s.staleBypass || s.aroundInstalled }
  | .dispatchFullClos =>
      some s

def mopCacheInit : MopCacheState :=
  { gfGen := 0, cachedGen := 0, aroundInstalled := false, staleBypass := false }

def allMopCacheStates : List MopCacheState :=
  (List.range 2).flatMap fun gg =>
    [false, true].flatMap fun ar =>
      [false, true].map fun sb =>
        { gfGen := gg, cachedGen := 0, aroundInstalled := ar, staleBypass := sb }

def staleClosBypassThreat : ThreatGoal MopCacheState :=
  threat_query "unversioned-fastpath-stale-clos-bypass" (s : MopCacheState)
    severity: "critical"
    ?- s.staleBypass

def buggyMopCacheSpec : BusinessSpec MopCacheState MopCacheEffect where
  name := "buggy-unversioned-clos-fastpath"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyUnversionedCacheStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [staleClosBypassThreat]

def buggyMopCacheSys : BackwardSystem MopCacheState MopCacheEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == mopCacheInit)
    allMopCacheStates
    (forwardEdges mopCacheActions buggyUnversionedCacheStep)

/-- **Constructive Refutation (Stale Fast-Path Bypass)**: Checking only
`(eq? policy Default.)` without comparing `clos-generic-generation` silently
bypasses a dynamically installed CLOS `:around` method (`staleBypass = true`). -/
theorem clos_unversioned_fastpath_stale_bypass_refuted :
    ∃ tr, refuteBusinessThreats buggyMopCacheSpec buggyMopCacheSys allMopCacheStates 6 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyMopCacheSys.isInit buggyMopCacheSys.stepRel s →
        buggyMopCacheSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyMopCacheSpec buggyMopCacheSys allMopCacheStates 6 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyMopCacheSpec buggyMopCacheSys allMopCacheStates 6 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggyMopCacheSpec buggyMopCacheSys allMopCacheStates 6 64 tr h⟩

/-- Generation-checked fast-path guard (`(and (eq? policy Default.) (fx= (clos-generic-generation gf) gen0))`):
admits `dispatchFastPath` ONLY when `gfGen == cachedGen`. -/
def closGenCheckedAdmits (s : MopCacheState) (e : MopCacheEffect) : Bool :=
  match e with
  | .dispatchFastPath => s.gfGen == s.cachedGen
  | _                 => true

def forbidStaleClosFastPath : SealedGuard MopCacheState MopCacheEffect :=
  forbid_rule "require-clos-generic-generation-match" (s : MopCacheState) (e : MopCacheEffect)
    reason: "O(1) CLOS fast path must fall back to full CLOS dispatch whenever clos-generic-generation changes"
    :- closGenCheckedAdmits s e = false

/-- Invariant pinning `cachedGen = 0` so `installAroundOverride` (`gfGen := 1`)
is unconditionally distinct from `cachedGen`. -/
def closGenCacheSafeInv (s : MopCacheState) : Prop :=
  s.cachedGen = 0 ∧ s.staleBypass = false ∧ (s.aroundInstalled = true → s.gfGen ≠ s.cachedGen)

def safeClosGenCacheBaseSpec : BusinessSpec MopCacheState MopCacheEffect where
  name := "safe-generation-checked-clos-fastpath"
  protocol :=
    { inv := closGenCacheSafeInv
      authorized := fun s e => closGenCheckedAdmits s e = true
      transition := fun s e s' => buggyUnversionedCacheStep s e = some s'
      step_sound := by
        intro s e s' hInv hAuth hStep
        rcases hInv with ⟨hC0, hStale, hGenBump⟩
        cases e with
        | installAroundOverride =>
            simp only [buggyUnversionedCacheStep] at hStep
            by_cases hG : s.gfGen ≥ 1
            · simp [hG] at hStep
            · simp only [hG, ↓reduceIte, Option.some.injEq] at hStep
              subst hStep
              exact ⟨hC0, hStale, by intro _; dsimp; omega⟩
        | dispatchFastPath =>
            simp only [closGenCheckedAdmits, beq_iff_eq] at hAuth
            simp only [buggyUnversionedCacheStep, Option.some.injEq] at hStep
            subst hStep
            have hNoAround : s.aroundInstalled = false := by
              cases hAr : s.aroundInstalled
              · rfl
              · exact absurd hAuth (hGenBump hAr)
            exact ⟨hC0, by simp [hStale, hNoAround], hGenBump⟩
        | dispatchFullClos =>
            simp only [buggyUnversionedCacheStep, Option.some.injEq] at hStep
            subst hStep
            exact ⟨hC0, hStale, hGenBump⟩ }
  threats := [staleClosBypassThreat]

def safeClosGenCacheSpec : BusinessSpec MopCacheState MopCacheEffect :=
  business_refine safeClosGenCacheBaseSpec where
    sealed_guard: forbidStaleClosFastPath
    threat: staleClosBypassThreat

def closGenCacheRuntimeMonitor : RuntimeMonitor safeClosGenCacheSpec where
  decideAuth := closGenCheckedAdmits
  applyStep := buggyUnversionedCacheStep
  sound_auth := by
    intro s e hDec
    refine ⟨hDec, ?_⟩
    simp [forbidStaleClosFastPath, hDec]
  sound_step := fun _ _ _ _ hStep => hStep

/-- **Certified Generation-Checked CLOS-MOP Monitor**:
Checking `clos-generic-generation == cachedGen` guarantees `staleBypass = false`
across EVERY unbounded trace of dynamic `:around` method installations and dispatches. -/
theorem clos_gen_checked_monitor_preserves_zero_stale_bypass
    (events : List MopCacheEffect) :
    closGenCacheSafeInv (closGenCacheRuntimeMonitor.enforceTrace mopCacheInit events).finalState :=
  closGenCacheRuntimeMonitor.enforceTrace_preserves_inv mopCacheInit events
    ⟨rfl, rfl, by intro h; cases h⟩

/-- Bridge to `LeanPoo.Proof.Gerbil.RuntimeCacheAlignment`:
a generation-guarded `O(1)` fast path returns the cached pure default decision
only when the table/generic generation matches AND no deleted sentinel is observed. -/
def genGuardedDispatch {α : Type} (sameProto : Bool) (gfGen cachedGen : Nat)
    (cached : LeanPoo.Proof.Gerbil.RuntimeCacheAlignment.WeakLookup α)
    (fullClosFallback : α) : α :=
  if sameProto && (gfGen == cachedGen) then
    LeanPoo.Proof.Gerbil.RuntimeCacheAlignment.internWeakShape cached fullClosFallback
  else
    fullClosFallback

/-- **`RuntimeCacheAlignment` Fallback Soundness**:
Whenever either a custom prototype is passed (`sameProto = false`), a dynamic
`.defmethod` bumps `gfGen ≠ cachedGen`, or GC reclaims a weak cache entry
(`.deletedSentinel`), `genGuardedDispatch` unconditionally falls back to the
exact CLOS effective-method dispatch (`fullClosFallback`). -/
theorem clos_gen_guarded_dispatch_fallback_sound {α : Type}
    (sameProto : Bool) (gfGen cachedGen : Nat)
    (cached : LeanPoo.Proof.Gerbil.RuntimeCacheAlignment.WeakLookup α)
    (fullClosFallback : α) :
    (sameProto = false →
      genGuardedDispatch sameProto gfGen cachedGen cached fullClosFallback = fullClosFallback) ∧
    (gfGen ≠ cachedGen →
      genGuardedDispatch sameProto gfGen cachedGen cached fullClosFallback = fullClosFallback) ∧
    (genGuardedDispatch sameProto gfGen cachedGen .deletedSentinel fullClosFallback = fullClosFallback) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hP; simp [genGuardedDispatch, hP]
  · intro hNe
    have hBeq : (gfGen == cachedGen) = false := beq_false_of_ne hNe
    simp [genGuardedDispatch, hBeq]
  · by_cases hCond : (sameProto && (gfGen == cachedGen)) = true
    · simp [genGuardedDispatch, hCond,
        LeanPoo.Proof.Gerbil.RuntimeCacheAlignment.internWeakShape_deleted_rebuilds]
    · simp [genGuardedDispatch, hCond]

end BeyondTransformerEdvm.ResidencyLifecycleCacheAndStep0RefutationLaw
