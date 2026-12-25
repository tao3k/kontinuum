/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Code-Bound Formal Verification of Global POO-Slot and Struct-Dot-Field Atomic
  Cell Safety (`dev/proofs/lean/GlobalPooSlotAtomicCellSafety.lean`).

  Strict Division of Labor:
    - Lean 4 (this file, built directly on `tao3k/lean-poo`): UNBOUNDED algebraic,
      monotonicity, take-once, drain-conservation, and `BackwardSearch`
      attack-trace refutation theorems bound via `bind_code_contract` to the
      live cryptographic receipt in `LiveRefutationReceipts`.
    - Quint + ITF Differential Conformance (`global_poo_slot_atomic_cell_safety_spec.qnt`
      + `t/conformance/global-poo-slot-atomic-cell-itf-conformance.ss`
      + `t/conformance/suites/server/global-poo-slot-atomic-cell.json`):
      replays randomized traces, non-vacuity fault mutants, adversarial goals,
      and the Lean-exported attack JSON directly against the real Gerbil Scheme
      production modules.
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.GlobalPooSlotAtomicCellSafety

/-- Release-acquire atomic slot cell backing a POO object state field. -/
structure PooAtomicSlot where
  gen      : Nat
  val      : Nat
  observed : Nat
  h_obs_le : observed ≤ gen
  deriving Repr

def PooAtomicSlot.init (v : Nat) : PooAtomicSlot :=
  { gen := 0, val := v, observed := 0, h_obs_le := Nat.le_refl 0 }

def PooAtomicSlot.publishRelease (s : PooAtomicSlot) (newVal : Nat) : PooAtomicSlot :=
  { gen := s.gen + 1
    val := newVal
    observed := s.observed
    h_obs_le := Nat.le_trans s.h_obs_le (Nat.le_succ s.gen) }

def PooAtomicSlot.readAcquire (s : PooAtomicSlot) : PooAtomicSlot :=
  { gen := s.gen
    val := s.val
    observed := s.gen
    h_obs_le := Nat.le_refl s.gen }

theorem publishRelease_advances_gen (s : PooAtomicSlot) (v : Nat) :
    (s.publishRelease v).gen = s.gen + 1 := rfl

theorem readAcquire_observes_latest (s : PooAtomicSlot) :
    (s.readAcquire).observed = s.gen := rfl

theorem readAcquire_after_publish_monotonic (s : PooAtomicSlot) (v : Nat) :
    s.observed ≤ ((s.publishRelease v).readAcquire).observed := by
  simpa [PooAtomicSlot.publishRelease, PooAtomicSlot.readAcquire] using
    Nat.le_trans s.h_obs_le (Nat.le_succ s.gen)

/-- Atomic-swap take-once cell for POO handle, descriptor, server, and thread slots. -/
structure PooTakeOnceSlot where
  present      : Bool
  claimedCount : Nat
  deriving Repr

def PooTakeOnceSlot.initLive : PooTakeOnceSlot :=
  { present := true, claimedCount := 0 }

def PooTakeOnceSlot.takeOnce (s : PooTakeOnceSlot) : PooTakeOnceSlot × Bool :=
  if s.present then
    ({ present := false, claimedCount := s.claimedCount + 1 }, true)
  else
    (s, false)

theorem takeOnce_first_succeeds :
    (PooTakeOnceSlot.initLive.takeOnce).2 = true ∧
    (PooTakeOnceSlot.initLive.takeOnce).1.present = false ∧
    (PooTakeOnceSlot.initLive.takeOnce).1.claimedCount = 1 := by
  decide

theorem takeOnce_second_rejected (s : PooTakeOnceSlot) (h : s.present = false) :
    (s.takeOnce).2 = false ∧ (s.takeOnce).1 = s := by
  simp [PooTakeOnceSlot.takeOnce, h]

theorem takeOnce_at_most_once_from_live (s : PooTakeOnceSlot)
    (hInv : (s.present = true ∧ s.claimedCount = 0) ∨ (s.present = false ∧ s.claimedCount ≤ 1)) :
    let s' := (s.takeOnce).1
    (s'.present = true ∧ s'.claimedCount = 0) ∨ (s'.present = false ∧ s'.claimedCount ≤ 1) := by
  rcases hInv with ⟨hp, hc⟩ | ⟨hp, hc⟩
  · right
    simp [PooTakeOnceSlot.takeOnce, hp, hc]
  · right
    simp [PooTakeOnceSlot.takeOnce, hp, hc]

theorem takeOnce_preserves_bound (s : PooTakeOnceSlot) (h : s.claimedCount ≤ 1)
    (hLive : s.present = true → s.claimedCount = 0) :
    (s.takeOnce).1.claimedCount ≤ 1 := by
  cases hp : s.present with
  | false =>
    simpa [PooTakeOnceSlot.takeOnce, hp] using h
  | true =>
    have hc := hLive hp
    simp [PooTakeOnceSlot.takeOnce, hp, hc]

/-- Strictly monotonic security-policy version slot managed via atomic cell. -/
structure PooMonotonicPolicySlot where
  version     : Nat
  commitCount : Nat
  rejectCount : Nat
  deriving Repr

def PooMonotonicPolicySlot.init (v : Nat) : PooMonotonicPolicySlot :=
  { version := v, commitCount := 0, rejectCount := 0 }

def PooMonotonicPolicySlot.tryCommit (s : PooMonotonicPolicySlot) (cand : Nat) :
    PooMonotonicPolicySlot × Bool :=
  if cand > s.version then
    ({ version := cand, commitCount := s.commitCount + 1, rejectCount := s.rejectCount }, true)
  else
    ({ version := s.version, commitCount := s.commitCount, rejectCount := s.rejectCount + 1 }, false)

theorem policy_commit_monotonic (s : PooMonotonicPolicySlot) (cand : Nat) :
    s.version ≤ (s.tryCommit cand).1.version := by
  unfold PooMonotonicPolicySlot.tryCommit
  split
  · rename_i h
    exact Nat.le_of_lt h
  · exact Nat.le_refl s.version

theorem policy_commit_strict_when_accepted (s : PooMonotonicPolicySlot) (cand : Nat)
    (hAcc : (s.tryCommit cand).2 = true) :
    s.version < (s.tryCommit cand).1.version := by
  unfold PooMonotonicPolicySlot.tryCommit at hAcc ⊢
  split at hAcc
  · rename_i h
    simp [h]
  · cases hAcc

theorem policy_commit_stale_rejected (s : PooMonotonicPolicySlot) (cand : Nat)
    (hStale : cand ≤ s.version) :
    (s.tryCommit cand).2 = false ∧ (s.tryCommit cand).1.version = s.version := by
  have hNotGt : ¬ (cand > s.version) := Nat.not_lt.mpr hStale
  simp [PooMonotonicPolicySlot.tryCommit, hNotGt]

/-- Atomic drain lifecycle state for serving gateway POO slots. -/
structure PooDrainState where
  draining     : Bool
  inflight     : Nat
  drainedTotal : Nat
  drainRejects : Nat
  deriving Repr

def PooDrainState.init : PooDrainState :=
  { draining := false, inflight := 0, drainedTotal := 0, drainRejects := 0 }

def PooDrainState.enter (s : PooDrainState) : PooDrainState × Bool :=
  if s.draining then
    ({ s with drainRejects := s.drainRejects + 1 }, false)
  else
    ({ s with inflight := s.inflight + 1 }, true)

def PooDrainState.leave (s : PooDrainState) : PooDrainState :=
  let nextInflight := s.inflight - 1
  if s.draining then
    { s with inflight := nextInflight, drainedTotal := s.drainedTotal + 1 }
  else
    { s with inflight := nextInflight }

def PooDrainState.beginDrain (s : PooDrainState) : PooDrainState :=
  { s with draining := true }

theorem drain_enter_rejects_when_draining (s : PooDrainState) (h : s.draining = true) :
    (s.enter).2 = false ∧
    (s.enter).1.inflight = s.inflight ∧
    (s.enter).1.drainRejects = s.drainRejects + 1 := by
  simp [PooDrainState.enter, h]

theorem drain_begin_sticky_on_enter (s : PooDrainState) :
    ((s.beginDrain).enter).1.draining = true := by
  simp [PooDrainState.beginDrain, PooDrainState.enter]

theorem drain_leave_monotonic_drained (s : PooDrainState) :
    s.drainedTotal ≤ s.leave.drainedTotal := by
  unfold PooDrainState.leave
  cases s.draining <;> simp [Nat.le_succ]

/-- Global zero-violation seal for POO slots, struct dot-fields, and governor helpers. -/
structure GlobalPooSlotSeal where
  pooSlotRawBoxes        : Nat
  structDotFieldRawBoxes : Nat
  governorHelperRawBoxes : Nat
  deriving Repr

def GlobalPooSlotSeal.clean (s : GlobalPooSlotSeal) : Prop :=
  s.pooSlotRawBoxes = 0 ∧
  s.structDotFieldRawBoxes = 0 ∧
  s.governorHelperRawBoxes = 0

def GlobalPooSlotSeal.zero : GlobalPooSlotSeal :=
  { pooSlotRawBoxes := 0, structDotFieldRawBoxes := 0, governorHelperRawBoxes := 0 }

theorem global_poo_slot_seal_zero_clean :
    GlobalPooSlotSeal.clean GlobalPooSlotSeal.zero := by
  exact ⟨rfl, rfl, rfl⟩

theorem global_poo_slot_seal_total_zero (s : GlobalPooSlotSeal)
    (h : GlobalPooSlotSeal.clean s) :
    s.pooSlotRawBoxes + s.structDotFieldRawBoxes + s.governorHelperRawBoxes = 0 := by
  rcases h with ⟨h1, h2, h3⟩
  simp [h1, h2, h3]

/-! ## BackwardSearch Refutation & Real-Code Attack Trace Export -/

/-- Buggy non-atomic check-then-clear POO `fd-box` model: `(fdOpen, fdReleases)`.
Allows a second concurrent caller to observe the open descriptor before clear
and double-release `(0, 2)`. -/
private def buggyFdReleaseStep : (Nat × Nat) → List (String × (Nat × Nat))
  | (1, 0) => [("fd-release-first", (0, 1))]
  | (0, 1) => [("raw-box-double-release-race", (0, 2))]
  | _ => []

private def buggyFdReleaseSys : LeanPoo.Verification.BackwardSystem (Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, 0))
    [(1, 0), (0, 1), (0, 2)]
    buggyFdReleaseStep

/-- Backward search from the double-release bad state `(0, 2)` produces a
shortest concrete attack trace refuting at-most-once descriptor release (`s.2 ≤ 1`). -/
theorem backward_search_refutes_buggy_double_release :
    ¬ (∀ s, LeanPoo.Verification.Reachable buggyFdReleaseSys.isInit buggyFdReleaseSys.stepRel s →
        s.2 ≤ 1) := by
  apply LeanPoo.Verification.backwardSearch_refutes_invariant
    buggyFdReleaseSys [(0, 2)] (fun s => s.2 ≤ 1)
    6 32 ((32 + 1 + 1) * 16)
    { initial := (1, 0)
      steps := [("fd-release-first", (0, 1)),
                ("raw-box-double-release-race", (0, 2))] }
  · intro s hs hInv
    simp only [List.mem_singleton] at hs
    subst hs
    have hLe := hInv
    omega
  · rfl

/-- Fixed `atomic-box-swap!` model: once swapped to closed (`0`), subsequent
releases remain idempotent at `(0, 1)`. -/
private def fixedFdReleaseStep : (Nat × Nat) → List (String × (Nat × Nat))
  | (1, 0) => [("fd-release-first", (0, 1))]
  | (0, 1) => [("fd-release-dup-noop", (0, 1))]
  | _ => []

private def fixedFdReleaseSys : LeanPoo.Verification.BackwardSystem (Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, 0))
    [(1, 0), (0, 1), (0, 2)]
    fixedFdReleaseStep

/-- After replacing raw POO `fd-box` with `atomic-box-swap!`, backward search
from `(0, 2)` exhausts with zero counterexample. -/
theorem backward_search_fixed_atomic_swap_exhausts :
    (LeanPoo.Verification.backwardSearch fixedFdReleaseSys [(0, 2)] 6 32).isRefuted = false :=
  rfl

private def exportedPooDoubleReleaseAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggyFdReleaseSys [(0, 2)] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("fdOpen", Lean.Json.num s.1),
           ("fdReleases", Lean.Json.num s.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedPooDoubleReleaseAttackJson).isOk == true
#guard (exportedPooDoubleReleaseAttackJson.splitOn "raw-box-double-release-race").length > 1

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  globalPooSlotAtomicCellEntry
  proves: [publishRelease_advances_gen,
           readAcquire_after_publish_monotonic,
           takeOnce_first_succeeds,
           takeOnce_preserves_bound,
           policy_commit_monotonic,
           policy_commit_stale_rejected,
           drain_enter_rejects_when_draining,
           drain_leave_monotonic_drained,
           global_poo_slot_seal_zero_clean,
           backward_search_refutes_buggy_double_release,
           backward_search_fixed_atomic_swap_exhausts]

end Kontinuum.GlobalPooSlotAtomicCellSafety
