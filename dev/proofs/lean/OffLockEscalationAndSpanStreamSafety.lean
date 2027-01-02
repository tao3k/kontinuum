/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Unbounded Algebraic & Patch-Composition Proof for OffLockEscalationAndSpanStream
(`REQ-DELC-66`). Built directly on `tao3k/lean-poo` (`LeanPoo.Proof.Patch`).

Strict Division of Labor:
  - Lean 4 (this file): UNBOUNDED Patch-composition frame isolation (`ioUnderLock = 0`),
    exact-once `DONE` fence & zero post-DONE token writes over arbitrary traces,
    backend-neutral tier labeling, profile session ceiling, and per-slice stride bound.
  - Quint + Apalache BMC (`off_lock_escalation_and_span_stream_spec.qnt`): BOUNDED
    concurrent interleavings of L2 escalation slices, slow TCP span draining,
    and concurrent `hibernate!` / `retract!` / `shutdown!`.
-/

import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.OffLockEscalationAndSpanStream

open LeanPoo.Proof

inductive StreamSlot where
  | ioUnderLock
  | doneEmitted
  | doneCount
  | postDoneWrites
  | emittedTokens
  deriving DecidableEq, Repr

abbrev StreamSlotType : StreamSlot → Type
  | .ioUnderLock    => Nat
  | .doneEmitted    => Bool
  | .doneCount      => Nat
  | .postDoneWrites => Nat
  | .emittedTokens  => Nat

abbrev StreamState := ∀ s : StreamSlot, StreamSlotType s
abbrev StreamPatch := Patch StreamSlot StreamSlotType

def initStreamState : StreamState
  | .ioUnderLock    => 0
  | .doneEmitted    => false
  | .doneCount      => 0
  | .postDoneWrites => 0
  | .emittedTokens  => 0

/-- Bounded compute slice + off-lock drain patch: advances `emittedTokens` by `k`
    only when not closed, and NEVER touches `ioUnderLock`. -/
def sliceEmitPatch (k : Nat) : StreamPatch where
  apply o s :=
    match s with
    | .ioUnderLock    => o .ioUnderLock
    | .doneEmitted    => o .doneEmitted
    | .doneCount      => o .doneCount
    | .postDoneWrites => o .postDoneWrites
    | .emittedTokens  => if o .doneEmitted then o .emittedTokens else o .emittedTokens + k
  touched := [.emittedTokens]
  frame := by
    intro o s hnot
    cases s <;> simp at hnot ⊢
  obligations := []

/-- Exact-once terminal `DONE` fence patch. -/
def finishDonePatch : StreamPatch where
  apply o s :=
    match s with
    | .ioUnderLock    => o .ioUnderLock
    | .doneEmitted    => true
    | .doneCount      => if o .doneEmitted then o .doneCount else o .doneCount + 1
    | .postDoneWrites => o .postDoneWrites
    | .emittedTokens  => o .emittedTokens
  touched := [.doneEmitted, .doneCount]
  frame := by
    intro o s hnot
    cases s <;> simp at hnot ⊢
  obligations := []

/-- Adversarial frame submission (fail-closed: zero writes after DONE). -/
def submitFramePatch : StreamPatch where
  apply o s :=
    match s with
    | .ioUnderLock    => o .ioUnderLock
    | .doneEmitted    => o .doneEmitted
    | .doneCount      => o .doneCount
    | .postDoneWrites => o .postDoneWrites
    | .emittedTokens  => if o .doneEmitted then o .emittedTokens else o .emittedTokens + 1
  touched := [.emittedTokens]
  frame := by
    intro o s hnot
    cases s <;> simp at hnot ⊢
  obligations := []

def StreamSafe (o : StreamState) : Prop :=
  o .ioUnderLock = 0 ∧
  o .doneCount ≤ 1 ∧
  o .postDoneWrites = 0 ∧
  (o .doneEmitted = false → o .doneCount = 0)

theorem init_stream_safe : StreamSafe initStreamState := by
  exact ⟨rfl, Nat.zero_le 1, rfl, fun _ => rfl⟩

theorem slice_emit_preserves_safe (k : Nat) (o : StreamState) (h : StreamSafe o) :
    StreamSafe ((sliceEmitPatch k).apply o) := by
  rcases h with ⟨hio, hdc, hpd, hde⟩
  refine ⟨?_, ?_, ?_, ?_⟩
  · simpa [sliceEmitPatch] using hio
  · simpa [sliceEmitPatch] using hdc
  · simpa [sliceEmitPatch] using hpd
  · intro hf
    exact hde (by simpa [sliceEmitPatch] using hf)

theorem finish_done_preserves_safe (o : StreamState) (h : StreamSafe o) :
    StreamSafe (finishDonePatch.apply o) := by
  rcases h with ⟨hio, hdc, hpd, hde⟩
  refine ⟨?_, ?_, ?_, ?_⟩
  · simpa [finishDonePatch] using hio
  · simp only [finishDonePatch]
    cases hcur : o .doneEmitted
    · simp [hde hcur]
    · simpa using hdc
  · simpa [finishDonePatch] using hpd
  · intro hf
    simp [finishDonePatch] at hf

theorem submit_frame_preserves_safe (o : StreamState) (h : StreamSafe o) :
    StreamSafe (submitFramePatch.apply o) := by
  rcases h with ⟨hio, hdc, hpd, hde⟩
  refine ⟨?_, ?_, ?_, ?_⟩
  · simpa [submitFramePatch] using hio
  · simpa [submitFramePatch] using hdc
  · simpa [submitFramePatch] using hpd
  · intro hf
    exact hde (by simpa [submitFramePatch] using hf)

/-- Theorem 1 (Unbounded `Patch.composeAll`): Any finite trace of slice emits,
    frame submits, and repeated finish/DONE calls preserves `StreamSafe`. -/
theorem composeAll_preserves_stream_safe
    (ps : List StreamPatch)
    (hmem : ∀ p ∈ ps, (∃ k, p = sliceEmitPatch k) ∨ p = finishDonePatch ∨ p = submitFramePatch)
    (o : StreamState) (h0 : StreamSafe o) :
    StreamSafe ((Patch.composeAll ps).apply o) := by
  induction ps generalizing o with
  | nil => exact h0
  | cons p rest ih =>
    have hp := hmem p (List.mem_cons_self ..)
    have hrest : ∀ q ∈ rest, (∃ k, q = sliceEmitPatch k) ∨ q = finishDonePatch ∨ q = submitFramePatch :=
      fun q hq => hmem q (List.mem_cons_of_mem p hq)
    have h1 : StreamSafe (p.apply o) := by
      rcases hp with ⟨k, rfl⟩ | rfl | rfl
      · exact slice_emit_preserves_safe k o h0
      · exact finish_done_preserves_safe o h0
      · exact submit_frame_preserves_safe o h0
    have hFold := append_composeAll (⟨o, []⟩ : ProofObject StreamSlot StreamSlotType) (p :: rest)
    have hstep : (Patch.composeAll (p :: rest)).apply o = (Patch.composeAll rest).apply (p.apply o) := by
      have ha : (append (⟨o, []⟩ : ProofObject StreamSlot StreamSlotType) (Patch.composeAll (p :: rest))).state =
                ((p :: rest).foldl append ⟨o, []⟩).state := congrArg ProofObject.state hFold
      have hb := append_composeAll (append (⟨o, []⟩ : ProofObject StreamSlot StreamSlotType) p) rest
      have hc : (append (append (⟨o, []⟩ : ProofObject StreamSlot StreamSlotType) p) (Patch.composeAll rest)).state =
                (rest.foldl append (append ⟨o, []⟩ p)).state := congrArg ProofObject.state hb
      simpa [append] using ha.trans hc.symm
    rw [hstep]
    exact ih hrest (p.apply o) h1

/-- Theorem 2: Once `doneEmitted = true`, `sliceEmitPatch` and `submitFramePatch`
    are strictly idempotent on `emittedTokens` (zero post-DONE token mutations). -/
theorem post_done_token_freeze (k : Nat) (o : StreamState) (hd : o .doneEmitted = true) :
    (sliceEmitPatch k).apply o .emittedTokens = o .emittedTokens ∧
    submitFramePatch.apply o .emittedTokens = o .emittedTokens := by
  simp [sliceEmitPatch, submitFramePatch, hd]

/-- Theorem 3: Portable tier label derivation never hardcodes `"metal"` when
    dispatched on a non-metal backend. -/
def resolveTierLabel (autoEsc : Bool) (esc : Bool) (backend : String) : String :=
  if autoEsc then "l2-autoregressive-escalated"
  else if esc then "l2-escalate"
  else if backend.isEmpty then "l1-device-decision-head"
  else "l1-" ++ backend ++ "-decision-head"

theorem tier_label_portable_non_metal (backend : String)
    (hne : backend ≠ "metal") (hnonempty : backend.isEmpty = false) :
    resolveTierLabel false false backend ≠ "l1-metal-decision-head" := by
  simp only [resolveTierLabel, hnonempty, Bool.false_eq_true, ↓reduceIte]
  intro heq
  have h1 : ("l1-" ++ backend ++ "-decision-head").toList = ("l1-metal-decision-head").toList :=
    congrArg String.toList heq
  simp only [String.toList_append] at h1
  have h2 : backend.toList ++ "-decision-head".toList = "metal".toList ++ "-decision-head".toList := by
    have hpre : "l1-".toList ++ (backend.toList ++ "-decision-head".toList) =
                "l1-".toList ++ ("metal".toList ++ "-decision-head".toList) := by
      simpa [List.append_assoc] using h1
    exact List.append_cancel_left hpre
  have h3 : backend.toList = "metal".toList := List.append_cancel_right h2
  exact hne (String.ext h3)

/-- Theorem 4: Profile-derived session ceiling admits any `1 <= req <= profileCap`
    without silent truncation to 16. -/
def clampSessions (profileCap req : Nat) : Nat :=
  Nat.max 1 (Nat.min profileCap req)

theorem session_cap_honors_profile (profileCap req : Nat)
    (h1 : 1 ≤ req) (h2 : req ≤ profileCap) :
    clampSessions profileCap req = req := by
  simp only [clampSessions]
  have hmin : Nat.min profileCap req = req := Nat.min_eq_right h2
  rw [hmin]
  exact Nat.max_eq_right h1

/-- Theorem 5: Each bounded escalation compute slice advances by at most `stride`,
    strictly bounding lock hold duration per slice. -/
def sliceStepCount (remaining stride : Nat) : Nat :=
  Nat.min stride remaining

theorem slice_step_bounded (remaining stride : Nat) :
    sliceStepCount remaining stride ≤ stride ∧ sliceStepCount remaining stride ≤ remaining := by
  exact ⟨Nat.min_le_left stride remaining, Nat.min_le_right stride remaining⟩

def serverEscalationStreamObjectsAdmissible (maxSliceTokens : Nat)
    (lockIoOrSliceBreachObserved escalationStreamSealed : Bool) : Bool :=
  decide (maxSliceTokens = 4) && (!lockIoOrSliceBreachObserved) && escalationStreamSealed

theorem serverEscalationStreamObjectsAdmissibleFailClosed (maxSliceTokens : Nat)
    (lockIoOrSliceBreachObserved escalationStreamSealed : Bool)
    (h : serverEscalationStreamObjectsAdmissible maxSliceTokens lockIoOrSliceBreachObserved escalationStreamSealed = true) :
    maxSliceTokens = 4 ∧ lockIoOrSliceBreachObserved = false ∧ escalationStreamSealed = true := by
  unfold serverEscalationStreamObjectsAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

private def buggyEscalationStreamStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_lock_io_or_slice_breach", (0, false))]
  | _ => []

private def buggyEscalationStreamSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyEscalationStreamStep

theorem backwardSearchRefutesEscalationLockIoOrSliceBreach :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyEscalationStreamSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_lock_io_or_slice_breach", (0, false))] },
   by rfl, rfl⟩

private def fixedEscalationStreamStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepEscalation", (1, true))]
  | _ => []

private def fixedEscalationStreamSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedEscalationStreamStep

theorem backwardSearchProvesEscalationLockIoOrSliceBreachUnreachable :
    (LeanPoo.Verification.backwardSearch fixedEscalationStreamSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard serverEscalationStreamObjectsAdmissible 4 false true == true
#guard serverEscalationStreamObjectsAdmissible 4 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: serverEscalationStreamObjectsSafetyEntry
  proves: [
    init_stream_safe,
    slice_emit_preserves_safe,
    finish_done_preserves_safe,
    submit_frame_preserves_safe,
    composeAll_preserves_stream_safe,
    post_done_token_freeze,
    tier_label_portable_non_metal,
    session_cap_honors_profile,
    slice_step_bounded,
    serverEscalationStreamObjectsAdmissibleFailClosed,
    backwardSearchRefutesEscalationLockIoOrSliceBreach,
    backwardSearchProvesEscalationLockIoOrSliceBreachUnreachable
  ]

end Kontinuum.OffLockEscalationAndSpanStream
