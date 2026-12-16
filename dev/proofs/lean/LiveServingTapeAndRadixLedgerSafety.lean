/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Runtime.LiveServingTapeAndRadixLedger
  Feature:   LiveServingTapeAndRadixLedgerSafety

  Unbounded universal safety proofs and kernel-verified `BackwardSearch`
  reverse-thinking refutation for Constitutional `54.02` + Law 26 live serving:
    1. `SAC-23` (`tape-handle-rebind-admissible?`): O(1) `stage-slot = 0 -> 1`
       compiled tape-template handle rebind cloning requires positive dispatch
       count, complete 256B backing buffer, and pairwise-disjoint non-negative
       `(tok, plan, oopp)` handles (bijective zero-aliasing `0-ULP` identity).
    2. `SAC-24` (`natural-fork-trigger-b-frontier-valid?`): live `Trigger-B`
       mid-stream natural-fork frontier-token commit fails closed on unlatched
       state, `< 2` headings, negative/EOS frontier token, `< 48` remaining
       budget, or zero observed `B = 1` tokens.
    3. `SAC-25` (`radix-ledger-branch-lookup-admissible?`): Constitutional
       Law 26 (`RC-1c`/`RC-1d`) live multi-branch Host-RAM radix-prefix ledger
       fails closed on cross-slot/cross-epoch mismatch, pending eviction,
       out-of-bounds LCP, or branch-table occupancy overflow (`cross-scope-hits = 0`).
-/

import LeanPoo.Verification.BackwardSearch

namespace Kontinuum.LiveServingTapeAndRadixLedger

open LeanPoo.Verification

/-! ## 1. Unbounded Mathematical Models of SSOT Policy (`SAC-23..25`) -/

/-- Pure model of `tape-handle-rebind-admissible?` (`SAC-23`):
models optional OOPP handles via `Option Nat` (`none` = `< 0` absent). -/
def tapeHandleRebindAdmissible
    (nDispatches tapeBytes tok0 tok1 plan0 plan1 : Nat)
    (oopp0 oopp1 : Option Nat) : Bool :=
  let ooppOk : Bool :=
    match oopp0, oopp1 with
    | none, none => true
    | some o0, some o1 =>
        decide (o0 ≠ o1) &&
        decide (o0 ≠ tok0) && decide (o0 ≠ tok1) &&
        decide (o0 ≠ plan0) && decide (o0 ≠ plan1) &&
        decide (o1 ≠ tok0) && decide (o1 ≠ tok1) &&
        decide (o1 ≠ plan0) && decide (o1 ≠ plan1)
    | _, _ => false
  decide (nDispatches > 0) &&
  decide (tapeBytes ≥ nDispatches * 256) &&
  decide (tok0 ≠ tok1) &&
  decide (plan0 ≠ plan1) &&
  decide (tok0 ≠ plan0) && decide (tok0 ≠ plan1) &&
  decide (tok1 ≠ plan0) && decide (tok1 ≠ plan1) &&
  ooppOk

/-- Pure model of `natural-fork-trigger-b-frontier-valid?` (`SAC-24`):
`lastTok` is modeled as `Option Nat` (`none` = `< 0` invalid). -/
def naturalForkTriggerBFrontierValid
    (ready : Bool) (headingsCount : Nat) (lastTok : Option Nat)
    (isEos : Bool) (remToks observedCount : Nat) : Bool :=
  ready &&
  decide (headingsCount ≥ 2) &&
  lastTok.isSome &&
  (!isEos) &&
  decide (remToks ≥ 48) &&
  decide (observedCount > 0)

/-- Pure model of Law 26 `radix-ledger-branch-lookup-admissible?` (`SAC-25`). -/
def radixLedgerBranchLookupAdmissible
    (reqSlot entrySlot reqEpoch entryEpoch entryLcp totalToks : Nat)
    (evictPending : Bool) (maxBranches activeBranches : Nat) : Bool :=
  decide (reqSlot > 0) &&
  decide (reqSlot = entrySlot) &&
  decide (reqEpoch = entryEpoch) &&
  decide (entryLcp > 0) &&
  decide (entryLcp ≤ totalToks) &&
  (!evictPending) &&
  decide (maxBranches > 0) &&
  decide (activeBranches ≤ maxBranches)

/-! ## 2. Unbounded Universal Safety Theorems (`SAC-23..25`) -/

/-- Theorem SAC-23 (Bijective Zero-Aliasing Stage-Slot Tape Rebind Safety):
`tapeHandleRebindAdmissible` fails closed whenever dispatch count is zero, the
tape buffer is truncated (`tapeBytes < nDispatches * 256`), any `(tok, plan)`
handles collide, or OOPP handles are half-present/aliased; and whenever admitted,
`(tok0, plan0)` and `(tok1, plan1)` form a strictly disjoint bijective swap. -/
theorem tape_handle_rebind_bijective_and_bounded
    (nDispatches tapeBytes tok0 tok1 plan0 plan1 : Nat)
    (oopp0 oopp1 : Option Nat) :
    ((nDispatches = 0 ∨ tapeBytes < nDispatches * 256 ∨ tok0 = tok1 ∨
      plan0 = plan1 ∨ tok0 = plan0 ∨ tok0 = plan1 ∨ tok1 = plan0 ∨ tok1 = plan1) →
      tapeHandleRebindAdmissible nDispatches tapeBytes tok0 tok1 plan0 plan1 oopp0 oopp1 = false) ∧
    (tapeHandleRebindAdmissible nDispatches tapeBytes tok0 tok1 plan0 plan1 oopp0 oopp1 = true →
      nDispatches > 0 ∧ tapeBytes ≥ nDispatches * 256 ∧
      tok0 ≠ tok1 ∧ plan0 ≠ plan1 ∧
      tok0 ≠ plan0 ∧ tok0 ≠ plan1 ∧ tok1 ≠ plan0 ∧ tok1 ≠ plan1) := by
  constructor
  · intro h
    unfold tapeHandleRebindAdmissible
    rcases h with rfl | hTrunc | hTok | hPlan | hTp0 | hTp1 | hTp2 | hTp3
    · simp
    · have hNot : ¬ (tapeBytes ≥ nDispatches * 256) := by omega
      simp [hNot]
    · simp [hTok]
    · simp [hPlan]
    · simp [hTp0]
    · simp [hTp1]
    · simp [hTp2]
    · simp [hTp3]
  · intro hAdmit
    unfold tapeHandleRebindAdmissible at hAdmit
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdmit
    rcases hAdmit with ⟨⟨⟨⟨⟨⟨⟨⟨hNd, hTb⟩, hT⟩, hP⟩, h00⟩, h01⟩, h10⟩, h11⟩, _⟩
    exact ⟨hNd, hTb, hT, hP, h00, h01, h10, h11⟩

/-- Theorem SAC-23b (Half-Absent OOPP Fails Closed):
An unmatched OOPP handle pair (`(some _, none)` or `(none, some _)`) is ALWAYS
rejected by `tapeHandleRebindAdmissible`. -/
theorem tape_handle_rebind_rejects_half_oopp
    (nDispatches tapeBytes tok0 tok1 plan0 plan1 o : Nat) :
    tapeHandleRebindAdmissible nDispatches tapeBytes tok0 tok1 plan0 plan1 (some o) none = false ∧
    tapeHandleRebindAdmissible nDispatches tapeBytes tok0 tok1 plan0 plan1 none (some o) = false := by
  constructor <;> simp [tapeHandleRebindAdmissible]

/-- Theorem SAC-24 (Live `Trigger-B` Frontier-Token Commit Soundness):
`naturalForkTriggerBFrontierValid` fails closed on unlatched state, `< 2`
headings, missing/negative token, EOS frontier token, `< 48` remaining tokens,
or zero observed `B = 1` tokens; and returns `true` iff all 6 invariants hold. -/
theorem natural_fork_trigger_b_frontier_sound
    (ready : Bool) (headingsCount : Nat) (lastTok : Option Nat)
    (isEos : Bool) (remToks observedCount : Nat) :
    ((ready = false ∨ headingsCount < 2 ∨ lastTok = none ∨
      isEos = true ∨ remToks < 48 ∨ observedCount = 0) →
      naturalForkTriggerBFrontierValid ready headingsCount lastTok isEos remToks observedCount = false) ∧
    ((ready = true ∧ headingsCount ≥ 2 ∧ lastTok.isSome = true ∧
      isEos = false ∧ remToks ≥ 48 ∧ observedCount > 0) →
      naturalForkTriggerBFrontierValid ready headingsCount lastTok isEos remToks observedCount = true) := by
  constructor
  · intro h
    unfold naturalForkTriggerBFrontierValid
    rcases h with rfl | hHdg | rfl | rfl | hRem | rfl
    · simp
    · have hNot : ¬ (headingsCount ≥ 2) := by omega
      simp [hNot]
    · simp
    · simp
    · have hNot : ¬ (remToks ≥ 48) := by omega
      simp [hNot]
    · simp
  · intro ⟨hR, hH, hT, hE, hRem, hObs⟩
    unfold naturalForkTriggerBFrontierValid
    simp [hR, hH, hT, hE, hRem, hObs]

/-- Theorem SAC-25 (Law 26 `RC-1c`/`RC-1d` Bounded Multi-Branch Radix Ledger Isolation):
`radixLedgerBranchLookupAdmissible` strictly enforces zero cross-slot or
cross-epoch bleed, zero reuse during pending eviction, positive bounded LCP,
and bounded host-RAM branch table occupancy (`activeBranches ≤ maxBranches`). -/
theorem radix_ledger_branch_lookup_isolated_and_bounded
    (reqSlot entrySlot reqEpoch entryEpoch entryLcp totalToks : Nat)
    (evictPending : Bool) (maxBranches activeBranches : Nat) :
    ((reqSlot = 0 ∨ reqSlot ≠ entrySlot ∨ reqEpoch ≠ entryEpoch ∨
      entryLcp = 0 ∨ entryLcp > totalToks ∨ evictPending = true ∨
      maxBranches = 0 ∨ activeBranches > maxBranches) →
      radixLedgerBranchLookupAdmissible
        reqSlot entrySlot reqEpoch entryEpoch entryLcp totalToks
        evictPending maxBranches activeBranches = false) ∧
    ((reqSlot > 0 ∧ reqSlot = entrySlot ∧ reqEpoch = entryEpoch ∧
      entryLcp > 0 ∧ entryLcp ≤ totalToks ∧ evictPending = false ∧
      maxBranches > 0 ∧ activeBranches ≤ maxBranches) →
      radixLedgerBranchLookupAdmissible
        reqSlot entrySlot reqEpoch entryEpoch entryLcp totalToks
        evictPending maxBranches activeBranches = true) := by
  constructor
  · intro h
    unfold radixLedgerBranchLookupAdmissible
    rcases h with rfl | hSl | hEp | rfl | hGt | rfl | rfl | hOv
    · simp
    · simp [hSl]
    · simp [hEp]
    · simp
    · have hNot : ¬ (entryLcp ≤ totalToks) := by omega
      simp [hNot]
    · simp
    · simp
    · have hNot : ¬ (activeBranches ≤ maxBranches) := by omega
      simp [hNot]
  · intro ⟨hPos, hSl, hEp, hLcp, hLe, hEv, hMax, hAct⟩
    subst hSl
    unfold radixLedgerBranchLookupAdmissible
    simp [hPos, hEp, hLcp, hLe, hEv, hMax, hAct]

/-! ## 3. Kernel-Verified `BackwardSearch` Reverse-Thinking Refutation -/

inductive TapeRadixState where
  | idle
  | safeLiveServing
  | badAliasedHandleRebind
  | badTriggerBBurstFrontierDrift
  | badCrossScopeBranchBleed
  deriving DecidableEq, Repr

inductive TapeRadixAction where
  | legacyAliasedRebind
  | legacyFreezeFrontierOnLatch
  | legacyCrossScopeBranchLookup
  | safeBijectiveStageSlotClone
  | safeTrackLatestBurstFrontier
  | safeBoundedScopedBranchLookup
  deriving DecidableEq, Repr

def legacyTapeRadixStepRel : TapeRadixState → TapeRadixAction → TapeRadixState → Prop
  | .idle, .legacyAliasedRebind,          .badAliasedHandleRebind        => True
  | .idle, .legacyFreezeFrontierOnLatch,  .badTriggerBBurstFrontierDrift => True
  | .idle, .legacyCrossScopeBranchLookup, .badCrossScopeBranchBleed      => True
  | _, _, _ => False

def legacyTapeRadixPreds : TapeRadixState → List (TapeRadixAction × TapeRadixState)
  | .badAliasedHandleRebind        => [(.legacyAliasedRebind, .idle)]
  | .badTriggerBBurstFrontierDrift => [(.legacyFreezeFrontierOnLatch, .idle)]
  | .badCrossScopeBranchBleed      => [(.legacyCrossScopeBranchLookup, .idle)]
  | _ => []

def legacyTapeRadixSys : BackwardSystem TapeRadixState TapeRadixAction where
  isInit := fun s => decide (s = .idle)
  stepRel := legacyTapeRadixStepRel
  predecessors := legacyTapeRadixPreds
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [legacyTapeRadixPreds] at hMem
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial

def safeTapeRadixStepRel : TapeRadixState → TapeRadixAction → TapeRadixState → Prop
  | .idle, .safeBijectiveStageSlotClone,   .safeLiveServing => True
  | .idle, .safeTrackLatestBurstFrontier,  .safeLiveServing => True
  | .idle, .safeBoundedScopedBranchLookup, .safeLiveServing => True
  | _, _, _ => False

def safeTapeRadixPreds : TapeRadixState → List (TapeRadixAction × TapeRadixState)
  | .safeLiveServing =>
      [(.safeBijectiveStageSlotClone, .idle),
       (.safeTrackLatestBurstFrontier, .idle),
       (.safeBoundedScopedBranchLookup, .idle)]
  | _ => []

def safeTapeRadixSys : BackwardSystem TapeRadixState TapeRadixAction where
  isInit := fun s => decide (s = .idle)
  stepRel := safeTapeRadixStepRel
  predecessors := safeTapeRadixPreds
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [safeTapeRadixPreds] at hMem
    rcases hMem with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ <;> trivial

/-- Theorem SAC-26 (Reverse-Thinking Refutation): Kernel `backwardSearch`
constructively synthesizes counterexample `AttackTrace`s reaching aliased
stage-slot handle rebind, `Trigger-B` burst frontier-token drift, and
cross-scope Law 26 radix branch bleed. -/
theorem legacy_tape_radix_refuted_by_backward_search :
    (∃ tr, backwardSearch legacyTapeRadixSys [.badAliasedHandleRebind] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyTapeRadixSys [.badTriggerBBurstFrontierDrift] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyTapeRadixSys [.badCrossScopeBranchBleed] 4 16 = .refuted tr) := by
  exact ⟨⟨{ initial := .idle, steps := [(.legacyAliasedRebind, .badAliasedHandleRebind)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacyFreezeFrontierOnLatch, .badTriggerBBurstFrontierDrift)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacyCrossScopeBranchLookup, .badCrossScopeBranchBleed)] }, rfl⟩⟩

/-- Theorem SAC-27 (Safe Exhaustion): Kernel `backwardSearch` exhausts ALL 3
bad states under the enforced SSOT safe system with ZERO reachable attacks. -/
theorem safe_tape_radix_exhausts_all_bad_states :
    backwardSearch safeTapeRadixSys
      [.badAliasedHandleRebind, .badTriggerBBurstFrontierDrift, .badCrossScopeBranchBleed] 4 16 =
    .exhausted 3 := rfl

end Kontinuum.LiveServingTapeAndRadixLedger
