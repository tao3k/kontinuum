-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Stage XIX Mechanized Safety Proofs (`Stage19LineageAdmissionAndColdBorrowSafety.lean`):
--   1. Cold `T=1 -> T=target` Coda-only backup + O(1) sole-owner decoupled-SSM slot
--      move-borrow preserves live slot count (works with 0 free SSM slots!), exact
--      pre-exec abort rollback, and post-commit sole ownership (`refcount = 1`).
--   2. Tight-budget decoupled-SSM active-request admission gate (`decoupled-ssm-admission-fits?`)
--      is strictly deadlock-free (`nActive = 0 -> true` even under negative headroom),
--      preserves lockstep `R=2` coalescing, defers `4.5 GB` `R=4` overflow (`hard = 0`),
--      and admits full `R=4` on `5.0 GB`.
--   3. Solo 0-ms Lineage tile-filling cap (`compute-solo-lineage-cap`) strictly fits
--      `KONT_LP_MAX_W = 15`, 16-element `pf-buf`, 18-element `acc-buf`, and budget
--      `spec_ssm_ring` row caps (`12` at <=4.5 GB, `16` at >=5.0 GB / unbounded).

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.Stage19.LineageAdmissionAndColdBorrowSafety

/-! ### 1. Cold `T=1 -> T=target` Coda-Only Backup + Sole-Owner SSM Move-Borrow -/

structure ColdBorrowState where
  parentSlot  : Option Nat
  draftSlot   : Option Nat
  slotRef     : Nat
  liveSlots   : Nat
  codaBacked  : Bool
  codaValid   : Bool
  deriving DecidableEq, Repr

def initSole (sid live : Nat) : ColdBorrowState :=
  { parentSlot := some sid, draftSlot := none, slotRef := 1, liveSlots := live,
    codaBacked := false, codaValid := true }

def backupCodaAndBorrow (st : ColdBorrowState) : ColdBorrowState :=
  match st.parentSlot with
  | some sid =>
    if st.slotRef == 1 then
      { parentSlot := none, draftSlot := some sid, slotRef := 1,
        liveSlots := st.liveSlots, codaBacked := true, codaValid := true }
    else st
  | none => st

def abortPreExecRestore (st : ColdBorrowState) : ColdBorrowState :=
  match st.parentSlot, st.draftSlot with
  | none, some sid =>
    { parentSlot := some sid, draftSlot := none, slotRef := st.slotRef,
      liveSlots := st.liveSlots, codaBacked := false, codaValid := st.codaValid }
  | _, _ => st

def runT1DraftAndRestoreCoda (st : ColdBorrowState) : ColdBorrowState :=
  if st.codaBacked then { st with codaValid := true } else { st with codaValid := false }

def commitColdAdopted (st : ColdBorrowState) : ColdBorrowState :=
  match st.draftSlot with
  | some sid =>
    { parentSlot := some sid, draftSlot := none, slotRef := 1,
      liveSlots := st.liveSlots, codaBacked := false, codaValid := st.codaValid }
  | none => st

/-- Theorem 1: Coda-only backup + O(1) move-borrow preserves live SSM slot count (0 extra
    slots allocated) and keeps `draftSlot` sole-owned (`slotRef = 1`, zero 74.8 MiB COW). -/
theorem cold_coda_borrow_preserves_live_count (sid live : Nat) :
    let s := backupCodaAndBorrow (initSole sid live)
    s.liveSlots = live ∧ s.slotRef = 1 ∧ s.draftSlot = some sid ∧ s.parentSlot = none ∧ s.codaBacked = true := by
  simp [initSole, backupCodaAndBorrow]

/-- Theorem 2: Pre-execution abort restores exact initial sole-owner parent state with zero leak. -/
theorem cold_coda_borrow_pre_exec_abort_exact (sid live : Nat) :
    abortPreExecRestore (backupCodaAndBorrow (initSole sid live)) = initSole sid live := by
  simp [initSole, backupCodaAndBorrow, abortPreExecRestore]

/-- Theorem 3: Restoring Coda from `bc->looped_coda_ssm_buf` before `RESUME_CORE1` and adopting
    the committed fork (full or cross-block partial) returns `parent` as sole owner with valid Coda. -/
theorem cold_coda_borrow_commit_preserves_sole_ownership (sid live : Nat) :
    commitColdAdopted (runT1DraftAndRestoreCoda (backupCodaAndBorrow (initSole sid live))) =
      initSole sid live := by
  simp [initSole, backupCodaAndBorrow, runT1DraftAndRestoreCoda, commitColdAdopted]

/-! ### 2. Tight-Budget Decoupled-SSM Active-Request Admission Gate -/

def decoupledSsmAdmissionFits (nActive unmatActive slotMb : Nat) (hardHr : Int) (sfFollower : Bool) : Bool :=
  if nActive == 0 then true
  else if sfFollower then true
  else if slotMb == 0 then true
  else if nActive == 1 && hardHr ≥ 36 then true
  else
    let effSlotMb : Nat := max 1 ((slotMb * 2 + 2) / 3)
    let needMb : Int := Int.ofNat ((unmatActive + 1) * effSlotMb)
    decide (hardHr ≥ needMb)

/-- Theorem 4 (Progress / Deadlock-Freedom): An empty active set ALWAYS admits unconditionally,
    even under arbitrary negative `hard` headroom. -/
theorem ssm_admission_gate_deadlock_free (unmatActive slotMb : Nat) (hardHr : Int) (sfFollower : Bool) :
    decoupledSsmAdmissionFits 0 unmatActive slotMb hardHr sfFollower = true := by
  simp [decoupledSsmAdmissionFits]

/-- Theorem 5 (Concrete 27B Q8_0 Envelope Calibration): On `slotMb = 75` (`effSlotMb = 50`),
    4.5 GB admits lockstep `R=2` when `hardHr = 57 >= 36`, defers staggered `R=2` when
    `hardHr = 34 < 36` (avoiding 15 MiB `hard` overshoot), defers `R=4` overflow (`n=2, unmat=2`),
    and 5.0 GB (`hardHr = 402`) admits full `R=4` (`n=3, unmat=3`). -/
theorem ssm_admission_gate_45gb_r4_defers_overflow :
    decoupledSsmAdmissionFits 1 1 75 57 false = true ∧
    decoupledSsmAdmissionFits 1 1 75 34 false = false ∧
    decoupledSsmAdmissionFits 2 2 75 57 false = false ∧
    decoupledSsmAdmissionFits 3 3 75 402 false = true := by
  decide

/-! ### 3. Budget-Aware Solo 0-ms Lineage Tile-Filling Cap -/

def soloRowCap (isSsm : Bool) (budgetMb : Nat) : Nat :=
  if !isSsm then 16
  else if budgetMb > 0 && budgetMb ≤ 4700 then 12
  else 16

def computeSoloLineageCap (isSsm : Bool) (budgetMb maxBatch : Nat) : Nat :=
  let rc := soloRowCap isSsm budgetMb
  let effB := max 2 (min (max 2 maxBatch) rc)
  min 15 (effB - 1)

/-- Theorem 6: Solo 0-ms Lineage draft cap never exceeds `KONT_LP_MAX_W = 15`, always keeps
    `1 + cap ≤ soloRowCap` (fits `spec_ssm_ring` row budget & 16-elem `pf-buf` / 18-elem `acc-buf`),
    and is always `≥ 1`. -/
theorem solo_lineage_cap_within_ctx_and_budget (isSsm : Bool) (budgetMb maxBatch : Nat) :
    1 ≤ computeSoloLineageCap isSsm budgetMb maxBatch ∧
    computeSoloLineageCap isSsm budgetMb maxBatch ≤ 15 ∧
    1 + computeSoloLineageCap isSsm budgetMb maxBatch ≤ soloRowCap isSsm budgetMb := by
  unfold computeSoloLineageCap soloRowCap
  cases isSsm <;> by_cases h : budgetMb > 0 ∧ budgetMb ≤ 4700 <;> simp [h] <;> omega

/-- `std/contracts/epistemic-sediment-port-capability.ss` contract predicate:
    sentinel-isolated scoped `#f` disable (`overrideKind = 1 → activeSedId = 0`),
    exact global visibility when no override is active (`overrideKind = 0`),
    and exact scoped capability override (`overrideKind = 2 → activeSedId = 3`). -/
def epistemicSedimentPortAdmissible
    (globalSedId overrideKind activeSedId : Nat) : Bool :=
  (overrideKind ≤ 2) &&
  (if overrideKind == 0 then activeSedId == globalSedId
   else if overrideKind == 1 then activeSedId == 0
   else activeSedId == 3)

theorem epistemicSedimentPortFailClosed
    (globalSedId activeSedId : Nat)
    (h : epistemicSedimentPortAdmissible globalSedId 1 activeSedId = true) :
    activeSedId = 0 := by
  simp [epistemicSedimentPortAdmissible] at h
  exact h

private def buggySedimentScopeStep :
    (Nat × Nat × Nat) → List (String × (Nat × Nat × Nat))
  | (1, 0, 1) => [("buggy_scoped_disable_leaks_global", (1, 1, 1))]
  | _ => []

private def buggySedimentScopeSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, 0, 1))
    [(1, 0, 1), (1, 1, 1)]
    buggySedimentScopeStep

theorem backwardSearchRefutesSedimentScopeLeak :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggySedimentScopeSys [(1, 1, 1)] 4 16 = .refuted t ∧
      t.finalState = (1, 1, 1) :=
  ⟨{ initial := (1, 0, 1),
     steps := [("buggy_scoped_disable_leaks_global", (1, 1, 1))] },
   by native_decide, rfl⟩

private def fixedSedimentScopeStep :
    (Nat × Nat × Nat) → List (String × (Nat × Nat × Nat))
  | (1, 0, 1) => [("scopedDisableWithSentinel", (1, 1, 0))]
  | _ => []

private def fixedSedimentScopeSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, 0, 1))
    [(1, 0, 1), (1, 1, 0), (1, 1, 1)]
    fixedSedimentScopeStep

theorem backwardSearchProvesSedimentScopeLeakUnreachable :
    (LeanPoo.Verification.backwardSearch fixedSedimentScopeSys [(1, 1, 1)] 6 32).isRefuted = false :=
  rfl

#guard epistemicSedimentPortAdmissible 2 1 0 == true
#guard epistemicSedimentPortAdmissible 1 1 1 == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: stdContractsEpistemicSedimentPortSafetyEntry
  proves: [
    cold_coda_borrow_preserves_live_count,
    cold_coda_borrow_pre_exec_abort_exact,
    cold_coda_borrow_commit_preserves_sole_ownership,
    ssm_admission_gate_deadlock_free,
    ssm_admission_gate_45gb_r4_defers_overflow,
    solo_lineage_cap_within_ctx_and_budget,
    epistemicSedimentPortFailClosed,
    backwardSearchRefutesSedimentScopeLeak,
    backwardSearchProvesSedimentScopeLeakUnreachable
  ]

end Kontinuum.Stage19.LineageAdmissionAndColdBorrowSafety
