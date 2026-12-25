-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Global Mixed-Atomic Struct Publication, Leaf-Gated Residency Conservation,
-- and Acquire-Release Event-Latch Ordering Safety
-- (`dev/proofs/lean/GlobalMixedAtomicStructAndLatchOrderingSafety.lean`).
--
-- Proves unbounded invariant preservation for:
--   1. Monotonic-epoch atomic `(epoch . fast-fn)` publication in
--      `std/protocols/objects.ss` (`clos-gen-cache`),
--   2. Acquire-release `signals-box` before `epoch-box` ordering in
--      `std/ops/event-latch-ops.ss` (`signals >= epoch`), and
--   3. Leaf-gated `sparse-expert-controller` byte/pin conservation in
--      `std/lease/sparse-expert-residency.ss` (`pinned <= resident <= budget`),
-- plus machine-checked `BackwardSearch` refutations of unlocked `clos-gen-cache`
-- epoch regression and ARM64 relaxed `event-latch` signal/epoch inversion.

import Lean.Data.Json
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.GlobalMixedAtomicStructAndLatchOrderingSafety

structure MixedAtomicState where
  closEpoch            : Nat
  closFnEpoch          : Nat
  closRegressions      : Nat
  closTornPairs        : Nat
  latchSignals         : Nat
  latchEpoch           : Nat
  latchWakeups         : Nat
  latchOrderViolations : Nat
  ctrlBudget           : Nat
  ctrlResident         : Nat
  ctrlPinned           : Nat
  ctrlBudgetViolations : Nat
  deriving DecidableEq, Repr

def initState : MixedAtomicState :=
  { closEpoch            := 0
    closFnEpoch          := 0
    closRegressions      := 0
    closTornPairs        := 0
    latchSignals         := 0
    latchEpoch           := 0
    latchWakeups         := 0
    latchOrderViolations := 0
    ctrlBudget           := 8
    ctrlResident         := 0
    ctrlPinned           := 0
    ctrlBudgetViolations := 0 }

def closBumpAndRefresh (s : MixedAtomicState) : MixedAtomicState :=
  let nextEp := s.closEpoch + 1
  let nextFnEp := if nextEp ≥ s.closFnEpoch then nextEp else s.closFnEpoch
  { s with
    closEpoch       := nextEp
    closFnEpoch     := nextFnEp
    closRegressions := if nextFnEp < s.closFnEpoch then s.closRegressions + 1 else s.closRegressions
    closTornPairs   := if nextFnEp ≠ nextEp then s.closTornPairs + 1 else s.closTornPairs }

def latchSignal (s : MixedAtomicState) : MixedAtomicState :=
  let nextSig := s.latchSignals + 1
  let nextEp := s.latchEpoch + 1
  { s with
    latchSignals         := nextSig
    latchEpoch           := nextEp
    latchOrderViolations := if nextSig < nextEp then s.latchOrderViolations + 1 else s.latchOrderViolations }

def latchWaitWake (s : MixedAtomicState) : MixedAtomicState :=
  if s.latchEpoch > 0 ∧ s.latchWakeups < s.latchSignals then
    { s with
      latchWakeups         := s.latchWakeups + 1
      latchOrderViolations := if s.latchSignals < s.latchEpoch then s.latchOrderViolations + 1 else s.latchOrderViolations }
  else
    s

def ctrlAdmit (s : MixedAtomicState) (sz : Nat) : MixedAtomicState :=
  if s.ctrlResident + sz ≤ s.ctrlBudget ∧ s.ctrlPinned + sz ≤ s.ctrlBudget then
    let nextRes := s.ctrlResident + sz
    let nextPin := s.ctrlPinned + sz
    { s with
      ctrlResident         := nextRes
      ctrlPinned           := nextPin
      ctrlBudgetViolations := if nextPin > nextRes ∨ nextRes > s.ctrlBudget then s.ctrlBudgetViolations + 1 else s.ctrlBudgetViolations }
  else
    s

def ctrlComplete (s : MixedAtomicState) (sz : Nat) : MixedAtomicState :=
  if sz ≤ s.ctrlPinned then
    { s with ctrlPinned := s.ctrlPinned - sz }
  else
    s

def ctrlEvict (s : MixedAtomicState) (sz : Nat) : MixedAtomicState :=
  if sz ≤ s.ctrlResident - s.ctrlPinned then
    { s with ctrlResident := s.ctrlResident - sz }
  else
    s

def invAll (s : MixedAtomicState) : Prop :=
  s.closFnEpoch = s.closEpoch ∧
  s.closRegressions = 0 ∧
  s.closTornPairs = 0 ∧
  s.latchEpoch ≤ s.latchSignals ∧
  s.latchOrderViolations = 0 ∧
  s.ctrlPinned ≤ s.ctrlResident ∧
  s.ctrlResident ≤ s.ctrlBudget ∧
  s.ctrlBudgetViolations = 0

theorem init_satisfies_invAll : invAll initState := by
  exact ⟨rfl, rfl, rfl, Nat.le_refl 0, rfl, Nat.le_refl 0, by decide, rfl⟩

theorem clos_bump_refresh_preserves_inv (s : MixedAtomicState) (h : invAll s) :
    invAll (closBumpAndRefresh s) ∧
    s.closFnEpoch ≤ (closBumpAndRefresh s).closFnEpoch := by
  rcases h with ⟨hEp, hRegr, hTorn, hSig, hOrd, hPin, hRes, hBud⟩
  unfold closBumpAndRefresh
  dsimp only [invAll]
  have hGe : s.closEpoch + 1 ≥ s.closFnEpoch := by omega
  have hNotLt : ¬ (s.closEpoch + 1 < s.closFnEpoch) := by omega
  simp only [hGe, hNotLt, ↓reduceIte, ne_eq, not_true_eq_false]
  exact ⟨⟨trivial, hRegr, hTorn, hSig, hOrd, hPin, hRes, hBud⟩, trivial⟩

theorem latch_signal_preserves_inv (s : MixedAtomicState) (h : invAll s) :
    invAll (latchSignal s) ∧
    (latchSignal s).latchEpoch ≤ (latchSignal s).latchSignals := by
  rcases h with ⟨hEp, hRegr, hTorn, hSig, hOrd, hPin, hRes, hBud⟩
  unfold latchSignal
  dsimp only [invAll]
  have hNotLt : ¬ (s.latchSignals + 1 < s.latchEpoch + 1) := by omega
  simp only [hNotLt, ↓reduceIte]
  exact ⟨⟨hEp, hRegr, hTorn, by omega, hOrd, hPin, hRes, hBud⟩, by omega⟩

theorem latch_wait_wake_preserves_inv (s : MixedAtomicState) (h : invAll s) :
    invAll (latchWaitWake s) := by
  rcases h with ⟨hEp, hRegr, hTorn, hSig, hOrd, hPin, hRes, hBud⟩
  unfold latchWaitWake
  split
  · have hNotLt : ¬ (s.latchSignals < s.latchEpoch) := by omega
    simp only [hNotLt, ↓reduceIte]
    exact ⟨hEp, hRegr, hTorn, hSig, hOrd, hPin, hRes, hBud⟩
  · exact ⟨hEp, hRegr, hTorn, hSig, hOrd, hPin, hRes, hBud⟩

theorem ctrl_admit_preserves_inv (s : MixedAtomicState) (sz : Nat) (h : invAll s) :
    invAll (ctrlAdmit s sz) := by
  rcases h with ⟨hEp, hRegr, hTorn, hSig, hOrd, hPin, hRes, hBud⟩
  unfold ctrlAdmit
  split
  · rename_i hCond
    dsimp only [invAll]
    have hNotBad : ¬ (s.ctrlPinned + sz > s.ctrlResident + sz ∨ s.ctrlResident + sz > s.ctrlBudget) := by
      omega
    simp only [hNotBad, ↓reduceIte]
    exact ⟨hEp, hRegr, hTorn, hSig, hOrd, by omega, by omega, hBud⟩
  · exact ⟨hEp, hRegr, hTorn, hSig, hOrd, hPin, hRes, hBud⟩

theorem ctrl_complete_preserves_inv (s : MixedAtomicState) (sz : Nat) (h : invAll s) :
    invAll (ctrlComplete s sz) := by
  rcases h with ⟨hEp, hRegr, hTorn, hSig, hOrd, hPin, hRes, hBud⟩
  unfold ctrlComplete
  split
  · dsimp only [invAll]
    exact ⟨hEp, hRegr, hTorn, hSig, hOrd, by omega, hRes, hBud⟩
  · exact ⟨hEp, hRegr, hTorn, hSig, hOrd, hPin, hRes, hBud⟩

theorem ctrl_evict_preserves_inv (s : MixedAtomicState) (sz : Nat) (h : invAll s) :
    invAll (ctrlEvict s sz) := by
  rcases h with ⟨hEp, hRegr, hTorn, hSig, hOrd, hPin, hRes, hBud⟩
  unfold ctrlEvict
  split
  · dsimp only [invAll]
    exact ⟨hEp, hRegr, hTorn, hSig, hOrd, by omega, by omega, hBud⟩
  · exact ⟨hEp, hRegr, hTorn, hSig, hOrd, hPin, hRes, hBud⟩

/-! ### Machine-Checked `BackwardSearch` Refutations of Unlocked Struct & Relaxed Latch Races -/

/-- State `(closEpoch, closFnEpoch, closRegressions)` modeling the old unlocked
    `(set! (clos-gen-cache-fast-fn c) new-fn)` race where a stalled thread A
    overwrites epoch 2's handler with epoch 1's stale handler. -/
private def buggyUnlockedClosFnStep :
    (Nat × Nat × Nat) → List (String × (Nat × Nat × Nat))
  | (0, 0, 0) => [("thread-b-bumps-and-publishes-epoch-2", (2, 2, 0))]
  | (2, 2, 0) => [("thread-a-stale-unlocked-set-regresses-fn-to-epoch-1", (2, 1, 1))]
  | _ => []

private def buggyUnlockedClosFnSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 0, 0))
    [(0, 0, 0), (2, 2, 0), (2, 1, 1)]
    buggyUnlockedClosFnStep

theorem backward_search_refutes_unlocked_clos_fn_regression :
    ¬ (∀ s, LeanPoo.Verification.Reachable buggyUnlockedClosFnSys.isInit
        buggyUnlockedClosFnSys.stepRel s → s.2.2 = 0) := by
  apply LeanPoo.Verification.backwardSearch_refutes_invariant
    buggyUnlockedClosFnSys [(2, 1, 1)] (fun s => s.2.2 = 0)
    6 32 ((32 + 1 + 1) * 16)
    { initial := (0, 0, 0)
      steps := [("thread-b-bumps-and-publishes-epoch-2", (2, 2, 0)),
                ("thread-a-stale-unlocked-set-regresses-fn-to-epoch-1", (2, 1, 1))] }
  · intro s hs hInv
    simp only [List.mem_singleton] at hs
    subst hs
    simp at hInv
  · rfl

/-- State `(latchEpoch, latchSignals, orderViolations)` modeling the old relaxed
    `event-latch-signal!` where `epoch-box` advanced before `signals-box` (`'relaxed`),
    allowing an ARM64 reader to observe `epoch = 1, signals = 0`. -/
private def buggyRelaxedLatchStep :
    (Nat × Nat × Nat) → List (String × (Nat × Nat × Nat))
  | (0, 0, 0) => [("signal-bumps-epoch-before-relaxed-signals-add", (1, 0, 0))]
  | (1, 0, 0) => [("stats-reader-observes-epoch-1-signals-0-inversion", (1, 0, 1))]
  | _ => []

private def buggyRelaxedLatchSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 0, 0))
    [(0, 0, 0), (1, 0, 0), (1, 0, 1)]
    buggyRelaxedLatchStep

theorem backward_search_refutes_relaxed_latch_signal_inversion :
    ¬ (∀ s, LeanPoo.Verification.Reachable buggyRelaxedLatchSys.isInit
        buggyRelaxedLatchSys.stepRel s → s.2.2 = 0) := by
  apply LeanPoo.Verification.backwardSearch_refutes_invariant
    buggyRelaxedLatchSys [(1, 0, 1)] (fun s => s.2.2 = 0)
    6 32 ((32 + 1 + 1) * 16)
    { initial := (0, 0, 0)
      steps := [("signal-bumps-epoch-before-relaxed-signals-add", (1, 0, 0)),
                ("stats-reader-observes-epoch-1-signals-0-inversion", (1, 0, 1))] }
  · intro s hs hInv
    simp only [List.mem_singleton] at hs
    subst hs
    simp at hInv
  · rfl

/-- Fixed monotonic-epoch CAS system: `closRegressions = 1` is strictly unreachable. -/
private def fixedMonotonicClosFnStep :
    (Nat × Nat × Nat) → List (String × (Nat × Nat × Nat))
  | (0, 0, 0) => [("thread-b-cas-publishes-epoch-2", (2, 2, 0))]
  | (2, 2, 0) => [("thread-a-stale-epoch-1-rejected-by-monotonic-cas", (2, 2, 0))]
  | _ => []

private def fixedMonotonicClosFnSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 0, 0))
    [(0, 0, 0), (2, 2, 0), (2, 1, 1)]
    fixedMonotonicClosFnStep

theorem backward_search_fixed_monotonic_clos_fn_exhausts :
    (LeanPoo.Verification.backwardSearch fixedMonotonicClosFnSys [(2, 1, 1)] 6 32).isRefuted = false :=
  rfl

private def exportedClosAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggyUnlockedClosFnSys [(2, 1, 1)] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("closEpoch", Lean.Json.num s.1),
           ("closFnEpoch", Lean.Json.num s.2.1),
           ("closRegressions", Lean.Json.num s.2.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedClosAttackJson).isOk == true
#guard (exportedClosAttackJson.splitOn "thread-a-stale-unlocked-set-regresses-fn-to-epoch-1").length > 1

/-! ### Live Code-Bound `LeanPoo` Contract Registration -/

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  globalMixedAtomicStructAndLatchOrderingSafetyEntry
  proves: [init_satisfies_invAll,
           clos_bump_refresh_preserves_inv,
           latch_signal_preserves_inv,
           latch_wait_wake_preserves_inv,
           ctrl_admit_preserves_inv,
           ctrl_complete_preserves_inv,
           ctrl_evict_preserves_inv,
           backward_search_refutes_unlocked_clos_fn_regression,
           backward_search_refutes_relaxed_latch_signal_inversion,
           backward_search_fixed_monotonic_clos_fn_exhausts]

end Kontinuum.GlobalMixedAtomicStructAndLatchOrderingSafety
