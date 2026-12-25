-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import LeanPoo.Functional.ComponentPublication
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.CancelCustody

/-- Source of retirement for one outstanding retain. Branch and ticket keys
    include their incarnation. Multiple host retains can share a drain event. -/
inductive Owner (Branch Ticket : Type) where
  | host (branch : Branch)
  | device (ticket : Ticket)
  deriving DecidableEq

inductive Event (Branch Ticket : Type) where
  | revoke (branch : Branch)
  | signal (ticket : Ticket)
  | safeDrain (branch : Branch)
  | retire (ticket : Ticket)

variable {B T : Type} [DecidableEq B] [DecidableEq T]

def authorizes : Owner B T → Event B T → Bool
  | .host b, .safeDrain b' => decide (b = b')
  | .device t, .retire t' => decide (t = t')
  | _, _ => false

/-- The raw release counter makes a second decrement observable. -/
structure Retain where
  held : Bool
  debits : Nat
  deriving DecidableEq

def releaseOnce (s : Retain) : Retain :=
  if s.held then ⟨false, s.debits + 1⟩ else s

theorem release_idempotent (s : Retain) : releaseOnce (releaseOnce s) = releaseOnce s := by
  rcases s with ⟨_ | _, n⟩ <;> rfl

/-- After cancellation fixes the set of outstanding leases, reason pointwise
    about every holder of every slab. safeDrain and retire denote admitted
    events: CPU quiescence and device completion are operational premises. -/
def replay (owner : Owner B T) (s : Retain) (events : List (Event B T)) : Retain :=
  events.foldl (fun state event => if authorizes owner event then releaseOnce state else state) s

theorem replay_exact (owner : Owner B T) (s : Retain) (events : List (Event B T)) :
    replay owner s events = if events.any (authorizes owner) then releaseOnce s else s := by
  induction events generalizing s with
  | nil => rfl
  | cons e es ih =>
    change replay owner (if authorizes owner e then releaseOnce s else s) es = _
    rw [ih]
    cases he : authorizes owner e <;> cases hs : es.any (authorizes owner) <;>
      simp [List.any_cons, he, hs, release_idempotent]

theorem outstanding_debits (owner : Owner B T) (events : List (Event B T)) :
    replay owner ⟨true, 0⟩ events =
      if events.any (authorizes owner) then ⟨false, 1⟩ else ⟨true, 0⟩ := by
  rw [replay_exact]; rfl

open LeanPoo.Functional.ComponentPublication
variable {Snapshot : Type} [DecidableEq Snapshot]

/-- Instantiate the LeanPoo serialized install with branch liveness among
    its approvals. Snapshot can include graph head, cut and generation. -/
def publish (expected current candidate : Snapshot) (live ticketAndClauseValid : Bool) :=
  install expected current candidate (live && ticketAndClauseValid)

theorem revoked_refuses (expected current candidate : Snapshot) (ok : Bool) :
    publish expected current candidate false ok = ⟨current, false⟩ :=
  refused expected current candidate

theorem stale_refuses (expected current candidate : Snapshot) (live ok : Bool)
    (h : current ≠ expected) :
    publish expected current candidate live ok = ⟨current, false⟩ :=
  stale expected current candidate _ h

theorem accepted_requires_live_head (expected current candidate : Snapshot) (live ok : Bool)
    (h : (publish expected current candidate live ok).accepted = true) :
    current = expected ∧ live = true ∧ ok = true := by
  obtain ⟨_, headEq, approved⟩ := accepted expected current candidate (live && ok) h
  exact ⟨headEq, Bool.and_eq_true_iff.mp approved⟩

/-! ## Code-Bound Stratum Ascent Engine Fixpoint & Epoch-Fenced Memo Safety
    (`compiler/stratum-graph-kv/ascent-engine.ss`) -/

private def ascentEngineGuardOk (memoEpoch memoEntries activeNodes invNodes picNodes spineHash : Nat) : Bool :=
  decide (memoEntries ≤ 64 ∧ invNodes ≤ activeNodes ∧ picNodes ≤ activeNodes - invNodes ∧
          memoEpoch = memoEpoch ∧ spineHash = spineHash)

theorem ascentEngineFixpointGuardFailClosed
    (memoEpoch memoEntries activeNodes invNodes picNodes spineHash : Nat) :
    ascentEngineGuardOk memoEpoch memoEntries activeNodes invNodes picNodes spineHash = true ↔
      (memoEntries ≤ 64 ∧ invNodes ≤ activeNodes ∧ picNodes ≤ activeNodes - invNodes) := by
  simp [ascentEngineGuardOk, decide_eq_true_eq]

private def buggyAscentStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (0, 1, false) => [("memoResetValidEpoch", (1, 0, false))]
  | (1, 0, false) => [("buggy_stale_memo_or_negative_spine_hash", (1, 65, true))]
  | _ => []

private def buggyAscentSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 1, false))
    [(0, 1, false), (1, 0, false), (1, 65, true)]
    buggyAscentStep

theorem backwardSearchRefutesAscentBypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyAscentSys [(1, 65, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (0, 1, false)
          , steps := [("memoResetValidEpoch", (1, 0, false)),
                      ("buggy_stale_memo_or_negative_spine_hash", (1, 65, true))] },
          by native_decide, rfl⟩

private def fixedAscentStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (0, 1, false) => [("memoResetValidEpoch", (1, 0, false))]
  | (1, 0, false) => [("epochFenceAndRejectNegSpine", (1, 0, false))]
  | _ => []

private def fixedAscentSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 1, false))
    [(0, 1, false), (1, 0, false), (1, 65, true)]
    fixedAscentStep

theorem backwardSearchFixedAscentExhausts :
    (LeanPoo.Verification.backwardSearch fixedAscentSys [(1, 65, true)] 6 32).isRefuted = false :=
  rfl

private def exportedAscentAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggyAscentSys [(1, 65, true)] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("memoEpoch", Lean.Json.num s.1),
           ("memoEntries", Lean.Json.num s.2.1),
           ("unsafeObserved", Lean.Json.bool s.2.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedAscentAttackJson).isOk == true
#guard (exportedAscentAttackJson.splitOn "buggy_stale_memo_or_negative_spine_hash").length > 1

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  stratumAscentEngineFixpointAndGuardSafetyEntry
  proves: [release_idempotent,
           ascentEngineFixpointGuardFailClosed,
           backwardSearchRefutesAscentBypass,
           backwardSearchFixedAscentExhausts]

end Kontinuum.CancelCustody
