/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Runtime.LiveServingTapeAndSpineSlab
  Feature:   LiveServingTapeAndSpineSlabSafety

  Unbounded universal safety proofs and kernel-verified `BackwardSearch`
  reverse-thinking refutation for Constitutional `54.02` + Law 26/27/28 live serving:
    1. `SAC-23` (`tape-handle-rebind-admissible?`): O(1) `stage-slot = 0 -> 1`
       compiled tape-template handle rebind cloning requires positive dispatch
       count, complete 256B backing buffer, and pairwise-disjoint non-negative
       `(tok, plan, oopp)` handles (bijective zero-aliasing `0-ULP` identity).
    2. `SAC-24` (`natural-fork-trigger-b-frontier-valid?`): live `Trigger-B`
       mid-stream natural-fork frontier-token commit fails closed on unlatched
       state, `< 2` headings, negative/EOS frontier token, `< 48` remaining
       budget, or zero observed `B = 1` tokens.
    3. `SAC-25` (`spine-ledger-branch-lookup-admissible?`): Constitutional
       Law 26 (`RC-1c`/`RC-1d`) live multi-branch Host-RAM stratum-spine slab
       ledger fails closed on cross-slot/cross-epoch mismatch, pending eviction,
       out-of-bounds LCP, or branch-table occupancy overflow (`cross-scope-hits = 0`).
    4. `SAC-28a` (`spine-slab-spill-admissible?`) & `SAC-28b`
       (`spine-slab-restore-admissible?`): Constitutional Law 26/27 GPU-zero
       Host-RAM branch-divergence KV+GDN spine-slab spill & 1-CB direct-to-live
       restore enforce nominal-pressure-only spill, Maxwell's Demon divergence &
       gain guards, bounded Host-RAM caps, strict `(slot, epoch)` isolation, and
       `0-ULP` recurrent GDN / SWA rewind safety (`[RED-NEG 97]`, `ZP-1c`).
    5. `SAC-29` (`natural-fork-trigger-b-join-separator`): `Trigger-B` mid-stream
       join separator emits `""` when `tailNl ≥ 2`, `"\n"` when `tailNl = 1`,
       and `"\n\n"` when `tailNl = 0`, preventing double blank lines (`\n\n\n\n`).
-/

import LeanPoo.Verification.BackwardSearch

namespace Kontinuum.LiveServingTapeAndSpineSlab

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

/-- Pure model of Law 26 `spine-ledger-branch-lookup-admissible?` (`SAC-25`). -/
def spineLedgerBranchLookupAdmissible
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

/-- Pure model of Law 26/27 `spine-slab-spill-admissible?` (`SAC-28a`). -/
def spineSlabSpillAdmissible
    (nominal liveOk ooppCompacted evictPending hasRecur : Bool)
    (ephTail liveKvLen liveLcp slabBytes maxSingleBytes maxTotalBytes minToks minDiverge : Nat) : Bool :=
  nominal &&
  liveOk &&
  (!ooppCompacted) &&
  (!evictPending) &&
  ((!hasRecur) || decide (ephTail = 0)) &&
  decide (minToks > 0) &&
  decide (minDiverge > 0) &&
  decide (liveKvLen ≥ minToks) &&
  decide (liveKvLen ≥ liveLcp + minDiverge) &&
  decide (slabBytes > 0) &&
  decide (maxSingleBytes > 0) &&
  decide (slabBytes ≤ maxSingleBytes) &&
  decide (maxSingleBytes ≤ maxTotalBytes)

/-- Pure model of Law 26/27 `spine-slab-restore-admissible?` (`SAC-28b`). -/
def spineSlabRestoreAdmissible
    (reqSlot entrySlot reqEpoch entryEpoch : Nat)
    (evictPending hasRecur rewindable : Bool)
    (slabLen lcpLen liveReuseLen totalToks minRestoreToks : Nat) : Bool :=
  decide (reqSlot > 0) &&
  decide (reqSlot = entrySlot) &&
  decide (reqEpoch = entryEpoch) &&
  decide (lcpLen > 0) &&
  decide (lcpLen ≤ totalToks) &&
  (!evictPending) &&
  decide (minRestoreToks > 0) &&
  decide (lcpLen ≥ minRestoreToks) &&
  decide (lcpLen > liveReuseLen) &&
  decide (lcpLen < totalToks) &&
  decide (slabLen > 0) &&
  decide (lcpLen ≤ slabLen) &&
  (decide (lcpLen = slabLen) || ((!hasRecur) && rewindable))

/-- Pure model of `natural-fork-trigger-b-join-separator` (`SAC-29`), returning the
number of inserted `\n` bytes (`0`, `1`, or `2`). -/
def triggerBJoinNewlines (tailNl : Nat) : Nat :=
  if tailNl ≥ 2 then 0 else if tailNl = 1 then 1 else 2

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

/-- Theorem SAC-25 (Law 26 `RC-1c`/`RC-1d` Bounded Multi-Branch Stratum-Spine Ledger Isolation):
`spineLedgerBranchLookupAdmissible` strictly enforces zero cross-slot or
cross-epoch bleed, zero reuse during pending eviction, positive bounded LCP,
and bounded host-RAM branch table occupancy (`activeBranches ≤ maxBranches`). -/
theorem spine_ledger_branch_lookup_isolated_and_bounded
    (reqSlot entrySlot reqEpoch entryEpoch entryLcp totalToks : Nat)
    (evictPending : Bool) (maxBranches activeBranches : Nat) :
    ((reqSlot = 0 ∨ reqSlot ≠ entrySlot ∨ reqEpoch ≠ entryEpoch ∨
      entryLcp = 0 ∨ entryLcp > totalToks ∨ evictPending = true ∨
      maxBranches = 0 ∨ activeBranches > maxBranches) →
      spineLedgerBranchLookupAdmissible
        reqSlot entrySlot reqEpoch entryEpoch entryLcp totalToks
        evictPending maxBranches activeBranches = false) ∧
    ((reqSlot > 0 ∧ reqSlot = entrySlot ∧ reqEpoch = entryEpoch ∧
      entryLcp > 0 ∧ entryLcp ≤ totalToks ∧ evictPending = false ∧
      maxBranches > 0 ∧ activeBranches ≤ maxBranches) →
      spineLedgerBranchLookupAdmissible
        reqSlot entrySlot reqEpoch entryEpoch entryLcp totalToks
        evictPending maxBranches activeBranches = true) := by
  constructor
  · intro h
    unfold spineLedgerBranchLookupAdmissible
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
    unfold spineLedgerBranchLookupAdmissible
    simp [hPos, hEp, hLcp, hLe, hEv, hMax, hAct]

/-! ## 3. Kernel-Verified `BackwardSearch` Reverse-Thinking Refutation -/

inductive TapeSpineState where
  | idle
  | safeLiveServing
  | badAliasedHandleRebind
  | badTriggerBBurstFrontierDrift
  | badCrossScopeBranchBleed
  deriving DecidableEq, Repr

inductive TapeSpineAction where
  | legacyAliasedRebind
  | legacyFreezeFrontierOnLatch
  | legacyCrossScopeBranchLookup
  | safeBijectiveStageSlotClone
  | safeTrackLatestBurstFrontier
  | safeBoundedScopedBranchLookup
  deriving DecidableEq, Repr

def legacyTapeSpineStepRel : TapeSpineState → TapeSpineAction → TapeSpineState → Prop
  | .idle, .legacyAliasedRebind,          .badAliasedHandleRebind        => True
  | .idle, .legacyFreezeFrontierOnLatch,  .badTriggerBBurstFrontierDrift => True
  | .idle, .legacyCrossScopeBranchLookup, .badCrossScopeBranchBleed      => True
  | _, _, _ => False

def legacyTapeSpinePreds : TapeSpineState → List (TapeSpineAction × TapeSpineState)
  | .badAliasedHandleRebind        => [(.legacyAliasedRebind, .idle)]
  | .badTriggerBBurstFrontierDrift => [(.legacyFreezeFrontierOnLatch, .idle)]
  | .badCrossScopeBranchBleed      => [(.legacyCrossScopeBranchLookup, .idle)]
  | _ => []

def legacyTapeSpineSys : BackwardSystem TapeSpineState TapeSpineAction where
  isInit := fun s => decide (s = .idle)
  stepRel := legacyTapeSpineStepRel
  predecessors := legacyTapeSpinePreds
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [legacyTapeSpinePreds] at hMem
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial

def safeTapeSpineStepRel : TapeSpineState → TapeSpineAction → TapeSpineState → Prop
  | .idle, .safeBijectiveStageSlotClone,   .safeLiveServing => True
  | .idle, .safeTrackLatestBurstFrontier,  .safeLiveServing => True
  | .idle, .safeBoundedScopedBranchLookup, .safeLiveServing => True
  | _, _, _ => False

def safeTapeSpinePreds : TapeSpineState → List (TapeSpineAction × TapeSpineState)
  | .safeLiveServing =>
      [(.safeBijectiveStageSlotClone, .idle),
       (.safeTrackLatestBurstFrontier, .idle),
       (.safeBoundedScopedBranchLookup, .idle)]
  | _ => []

def safeTapeSpineSys : BackwardSystem TapeSpineState TapeSpineAction where
  isInit := fun s => decide (s = .idle)
  stepRel := safeTapeSpineStepRel
  predecessors := safeTapeSpinePreds
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [safeTapeSpinePreds] at hMem
    rcases hMem with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ <;> trivial

/-- Theorem SAC-26 (Reverse-Thinking Refutation): Kernel `backwardSearch`
constructively synthesizes counterexample `AttackTrace`s reaching aliased
stage-slot handle rebind, `Trigger-B` burst frontier-token drift, and
cross-scope Law 26 stratum-spine branch bleed. -/
theorem legacy_tape_spine_refuted_by_backward_search :
    (∃ tr, backwardSearch legacyTapeSpineSys [.badAliasedHandleRebind] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyTapeSpineSys [.badTriggerBBurstFrontierDrift] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyTapeSpineSys [.badCrossScopeBranchBleed] 4 16 = .refuted tr) := by
  exact ⟨⟨{ initial := .idle, steps := [(.legacyAliasedRebind, .badAliasedHandleRebind)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacyFreezeFrontierOnLatch, .badTriggerBBurstFrontierDrift)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacyCrossScopeBranchLookup, .badCrossScopeBranchBleed)] }, rfl⟩⟩

/-- Theorem SAC-27 (Safe Exhaustion): Kernel `backwardSearch` exhausts ALL 3
bad states under the enforced SSOT safe system with ZERO reachable attacks. -/
theorem safe_tape_spine_exhausts_all_bad_states :
    backwardSearch safeTapeSpineSys
      [.badAliasedHandleRebind, .badTriggerBBurstFrontierDrift, .badCrossScopeBranchBleed] 4 16 =
    .exhausted 3 := rfl

/-! ## 4. Unbounded Universal Safety Theorems for Law 26/27 Host-RAM Slabs & Trigger-B Join (`SAC-28..30`) -/

/-- Theorem SAC-28a (Law 26/27 Branch-Divergence Spill Safety & Maxwell's Demon Guard):
`spineSlabSpillAdmissible` fails closed under non-nominal pressure, unaligned/compacted KV,
pending eviction, recurrent ephemeral-tail pollution (`hasRecur = true ∧ ephTail > 0`),
linear continuation (`liveKvLen < liveLcp + minDiverge`), or Host-RAM budget violation;
and whenever admitted, guarantees bounded Host-RAM (`slabBytes ≤ maxTotalBytes`),
genuine branch divergence, and zero recurrent ephemeral-tail waste. -/
theorem spine_slab_spill_bounded_and_divergent
    (nominal liveOk ooppCompacted evictPending hasRecur : Bool)
    (ephTail liveKvLen liveLcp slabBytes maxSingleBytes maxTotalBytes minToks minDiverge : Nat) :
    ((nominal = false ∨ liveOk = false ∨ ooppCompacted = true ∨ evictPending = true ∨
      (hasRecur = true ∧ ephTail > 0) ∨
      liveKvLen < minToks ∨ liveKvLen < liveLcp + minDiverge ∨
      slabBytes = 0 ∨ slabBytes > maxSingleBytes ∨ maxSingleBytes > maxTotalBytes) →
      spineSlabSpillAdmissible
        nominal liveOk ooppCompacted evictPending hasRecur ephTail
        liveKvLen liveLcp slabBytes maxSingleBytes maxTotalBytes minToks minDiverge = false) ∧
    (spineSlabSpillAdmissible
        nominal liveOk ooppCompacted evictPending hasRecur ephTail
        liveKvLen liveLcp slabBytes maxSingleBytes maxTotalBytes minToks minDiverge = true →
      nominal = true ∧ ooppCompacted = false ∧ evictPending = false ∧
      (hasRecur = false ∨ ephTail = 0) ∧
      liveKvLen ≥ liveLcp + minDiverge ∧ slabBytes ≤ maxTotalBytes) := by
  constructor
  · intro h
    unfold spineSlabSpillAdmissible
    rcases h with rfl | rfl | rfl | rfl | ⟨rfl, hEph⟩ | hMin | hDiv | rfl | hSb | hTot
    · simp
    · simp
    · simp
    · simp
    · have hNe : ephTail ≠ 0 := by omega
      simp [hNe]
    · have hNot : ¬ (liveKvLen ≥ minToks) := by omega
      simp [hNot]
    · have hNot : ¬ (liveKvLen ≥ liveLcp + minDiverge) := by omega
      simp [hNot]
    · simp
    · have hNot : ¬ (slabBytes ≤ maxSingleBytes) := by omega
      simp [hNot]
    · have hNot : ¬ (maxSingleBytes ≤ maxTotalBytes) := by omega
      simp [hNot]
  · intro hAdmit
    unfold spineSlabSpillAdmissible at hAdmit
    simp only [Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hAdmit
    rcases hAdmit with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨hNom, _⟩, hComp⟩, hEv⟩, hRec⟩, _⟩, _⟩, _⟩, hDiv⟩, _⟩, _⟩, hSb⟩, hTot⟩
    exact ⟨hNom, hComp, hEv, hRec, hDiv, by omega⟩

/-- Theorem SAC-28b (Law 26/27 `0-ULP` Host-RAM Slab Restore Soundness & `[RED-NEG 97]` GDN Safety):
`spineSlabRestoreAdmissible` strictly rejects cross-slot/cross-epoch access, pending eviction,
non-improving restore (`lcpLen ≤ liveReuseLen`), full-prompt saturation (`lcpLen ≥ totalToks`),
ANY recurrent GDN rewind (`hasRecur = true ∧ lcpLen < slabLen`), and ANY non-rewindable SWA
tail rewind (`rewindable = false ∧ lcpLen < slabLen`). -/
theorem spine_slab_restore_isolated_and_zero_ulp_exact
    (reqSlot entrySlot reqEpoch entryEpoch : Nat)
    (evictPending hasRecur rewindable : Bool)
    (slabLen lcpLen liveReuseLen totalToks minRestoreToks : Nat) :
    ((reqSlot = 0 ∨ reqSlot ≠ entrySlot ∨ reqEpoch ≠ entryEpoch ∨ evictPending = true ∨
      lcpLen ≤ liveReuseLen ∨ lcpLen ≥ totalToks ∨ lcpLen > slabLen ∨
      (hasRecur = true ∧ lcpLen < slabLen) ∨ (rewindable = false ∧ lcpLen < slabLen)) →
      spineSlabRestoreAdmissible
        reqSlot entrySlot reqEpoch entryEpoch evictPending hasRecur rewindable
        slabLen lcpLen liveReuseLen totalToks minRestoreToks = false) ∧
    (spineSlabRestoreAdmissible
        reqSlot entrySlot reqEpoch entryEpoch evictPending hasRecur rewindable
        slabLen lcpLen liveReuseLen totalToks minRestoreToks = true →
      reqSlot = entrySlot ∧ reqEpoch = entryEpoch ∧ evictPending = false ∧
      lcpLen > liveReuseLen ∧ lcpLen < totalToks ∧
      (lcpLen = slabLen ∨ (hasRecur = false ∧ rewindable = true))) := by
  constructor
  · intro h
    unfold spineSlabRestoreAdmissible
    rcases h with rfl | hSl | hEp | rfl | hGain | hSat | hGt | ⟨rfl, hLt⟩ | ⟨rfl, hLt⟩
    · simp
    · simp [hSl]
    · simp [hEp]
    · simp
    · have hNot : ¬ (lcpLen > liveReuseLen) := by omega
      simp [hNot]
    · have hNot : ¬ (lcpLen < totalToks) := by omega
      simp [hNot]
    · have hNot : ¬ (lcpLen ≤ slabLen) := by omega
      simp [hNot]
    · have hNe : lcpLen ≠ slabLen := by omega
      simp [hNe]
    · have hNe : lcpLen ≠ slabLen := by omega
      simp [hNe]
  · intro hAdmit
    unfold spineSlabRestoreAdmissible at hAdmit
    simp only [Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hAdmit
    rcases hAdmit with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨_, hSl⟩, hEp⟩, _⟩, _⟩, hEv⟩, _⟩, _⟩, hGain⟩, hSat⟩, _⟩, _⟩, hExact⟩
    exact ⟨hSl, hEp, hEv, hGain, hSat, hExact⟩

/-- Theorem SAC-29 (`Trigger-B` Paragraph-Break Normal Form):
For every trailing newline count `tailNl ≤ 2`, appending `triggerBJoinNewlines tailNl`
yields exact paragraph break count `tailNl + triggerBJoinNewlines tailNl = 2` (never 3 or 4). -/
theorem trigger_b_join_newlines_exact_paragraph_break (tailNl : Nat) (hLe : tailNl ≤ 2) :
    tailNl + triggerBJoinNewlines tailNl = 2 := by
  unfold triggerBJoinNewlines
  by_cases h2 : tailNl ≥ 2
  · simp [h2]; omega
  · by_cases h1 : tailNl = 1
    · simp [h1]
    · simp [h2, h1]; omega

inductive SlabRestoreState where
  | idle
  | safeSlabServing
  | badGdnPartialRewind
  | badSwaTailRewind
  | badPressureSwapSpill
  deriving DecidableEq, Repr

inductive SlabRestoreAction where
  | legacyRewindGdnSlab
  | legacyRewindWrappedSwaSlab
  | legacySpillUnderSwapPressure
  | safeExactGdnSlabRestore
  | safeOriginRewindableAttnRestore
  | safeNominalDivergenceSpill
  deriving DecidableEq, Repr

def legacySlabStepRel : SlabRestoreState → SlabRestoreAction → SlabRestoreState → Prop
  | .idle, .legacyRewindGdnSlab,          .badGdnPartialRewind  => True
  | .idle, .legacyRewindWrappedSwaSlab,   .badSwaTailRewind     => True
  | .idle, .legacySpillUnderSwapPressure, .badPressureSwapSpill => True
  | _, _, _ => False

def legacySlabPreds : SlabRestoreState → List (SlabRestoreAction × SlabRestoreState)
  | .badGdnPartialRewind  => [(.legacyRewindGdnSlab, .idle)]
  | .badSwaTailRewind     => [(.legacyRewindWrappedSwaSlab, .idle)]
  | .badPressureSwapSpill => [(.legacySpillUnderSwapPressure, .idle)]
  | _ => []

def legacySlabSys : BackwardSystem SlabRestoreState SlabRestoreAction where
  isInit := fun s => decide (s = .idle)
  stepRel := legacySlabStepRel
  predecessors := legacySlabPreds
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [legacySlabPreds] at hMem
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial

def safeSlabStepRel : SlabRestoreState → SlabRestoreAction → SlabRestoreState → Prop
  | .idle, .safeExactGdnSlabRestore,         .safeSlabServing => True
  | .idle, .safeOriginRewindableAttnRestore, .safeSlabServing => True
  | .idle, .safeNominalDivergenceSpill,      .safeSlabServing => True
  | _, _, _ => False

def safeSlabPreds : SlabRestoreState → List (SlabRestoreAction × SlabRestoreState)
  | .safeSlabServing =>
      [(.safeExactGdnSlabRestore, .idle),
       (.safeOriginRewindableAttnRestore, .idle),
       (.safeNominalDivergenceSpill, .idle)]
  | _ => []

def safeSlabSys : BackwardSystem SlabRestoreState SlabRestoreAction where
  isInit := fun s => decide (s = .idle)
  stepRel := safeSlabStepRel
  predecessors := safeSlabPreds
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [safeSlabPreds] at hMem
    rcases hMem with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ <;> trivial

/-- Theorem SAC-30 (Kernel `BackwardSearch` Refutation & Safe Exhaustion for Host-RAM Slabs):
Constructively refutes partial GDN rewind (`[RED-NEG 97]`), wrapped SWA tail rewind (`ZP-1c`),
and swap-pressure slab spills under legacy transitions, and exhausts all 3 bad states under
the SSOT safe system (`0` reachable attacks). -/
theorem slab_restore_backward_search_refutation_and_exhaustion :
    (∃ tr, backwardSearch legacySlabSys [.badGdnPartialRewind] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacySlabSys [.badSwaTailRewind] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacySlabSys [.badPressureSwapSpill] 4 16 = .refuted tr) ∧
    backwardSearch safeSlabSys
      [.badGdnPartialRewind, .badSwaTailRewind, .badPressureSwapSpill] 4 16 = .exhausted 3 := by
  exact ⟨⟨{ initial := .idle, steps := [(.legacyRewindGdnSlab, .badGdnPartialRewind)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacyRewindWrappedSwaSlab, .badSwaTailRewind)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacySpillUnderSwapPressure, .badPressureSwapSpill)] }, rfl⟩,
         rfl⟩

-- ============================================================================
-- 8. Constitutional Law 28 Zero-Drift & Pre-Ephemeral `mt-anchor` Slabs (`SAC-31..34`)
-- ============================================================================

/-- Mirrors `spine-slab-topology-certify-zero-drift?` (`std/algorithms/serving-acceleration-policy.ss`). -/
def spineSlabTopologyCertifyZeroDrift
    (exactTopoBytes observedBundleBytes nGlobal nSwa recurFixedBytes : Nat)
    (hasRecur : Bool) : Bool :=
  decide (exactTopoBytes > 0) &&
  decide (exactTopoBytes = observedBundleBytes) &&
  decide (nGlobal + nSwa > 0) &&
  (if hasRecur then decide (recurFixedBytes > 0) else decide (recurFixedBytes = 0))

/-- Mirrors `spine-slab-topology-fingerprint-match?`. -/
def spineSlabTopologyFingerprintMatch
    (slabNg liveNg slabNs liveNs slabRecB liveRecB slabGbpt liveGbpt slabSbpt liveSbpt : Nat) : Bool :=
  decide (slabNg = liveNg) &&
  decide (slabNs = liveNs) &&
  decide (liveNg + liveNs > 0) &&
  decide (slabRecB = liveRecB) &&
  decide (slabGbpt = liveGbpt) &&
  decide (slabSbpt = liveSbpt)

/-- Mirrors `spine-slab-mt-anchor-spill-admissible?`. -/
def spineSlabMtAnchorSpillAdmissible
    (nominal liveOk ooppCompacted evictPending hasRecur : Bool)
    (ephTail : Nat) (mtSlotValid : Bool) (bestLiveReuse : Nat)
    (mtIsLivePrefix kvPrefixIntact : Bool)
    (mtLen liveKvLen mtLcp slabBytes maxSingleSlabBytes maxTotalHostBytes minToks minDiverge : Nat) : Bool :=
  hasRecur &&
  decide (ephTail > 0) &&
  mtSlotValid &&
  decide (bestLiveReuse = 0) &&
  mtIsLivePrefix &&
  kvPrefixIntact &&
  decide (mtLen ≤ liveKvLen) &&
  spineSlabSpillAdmissible
    nominal liveOk ooppCompacted evictPending true 0
    mtLen mtLcp slabBytes maxSingleSlabBytes maxTotalHostBytes minToks minDiverge

/-- Mirrors `slot-prewarm-pruner-upgrade-needed?`. -/
def slotPrewarmPrunerUpgradeNeeded
    (activeTurns : Nat) (prunerEnabled hasBodyOnlyCache : Bool) : Bool :=
  decide (activeTurns = 0) && prunerEnabled && !hasBodyOnlyCache

/-- Theorem SAC-31a (Constitutional Law 28 `0`-Byte Live-Topology Drift Certification):
Any byte drift (`exactTopoBytes ≠ observedBundleBytes`), zero attention layers, or recurrent
buffer mismatch is fail-closed rejected; admission implies literal `0`-byte drift. -/
theorem spine_slab_topology_zero_drift_fail_closed
    (exactTopoBytes observedBundleBytes nGlobal nSwa recurFixedBytes : Nat)
    (hasRecur : Bool) :
    ((exactTopoBytes ≠ observedBundleBytes ∨ exactTopoBytes = 0 ∨ nGlobal + nSwa = 0 ∨
      (hasRecur = true ∧ recurFixedBytes = 0) ∨ (hasRecur = false ∧ recurFixedBytes > 0)) →
      spineSlabTopologyCertifyZeroDrift exactTopoBytes observedBundleBytes nGlobal nSwa recurFixedBytes hasRecur = false) ∧
    (spineSlabTopologyCertifyZeroDrift exactTopoBytes observedBundleBytes nGlobal nSwa recurFixedBytes hasRecur = true →
      exactTopoBytes > 0 ∧ exactTopoBytes = observedBundleBytes ∧ nGlobal + nSwa > 0) := by
  constructor
  · intro hBad
    unfold spineSlabTopologyCertifyZeroDrift
    rcases hBad with hDrift | hZero | hNoAttn | ⟨hRecT, hRecZ⟩ | ⟨hRecF, hRecPos⟩
    · simp [hDrift]
    · simp [hZero]
    · simp [hNoAttn]
    · simp [hRecT, hRecZ]
    · have hNe : recurFixedBytes ≠ 0 := by omega
      simp [hRecF, hNe]
  · intro hOk
    unfold spineSlabTopologyCertifyZeroDrift at hOk
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hOk
    rcases hOk with ⟨⟨⟨hPos, hEq⟩, hAttn⟩, _⟩
    exact ⟨hPos, hEq, hAttn⟩

/-- Theorem SAC-31b (Law 28 Fail-Closed Live Hardware-Topology Fingerprint Fence):
Any mismatch across `(ng, ns, recB, gbpt, sbpt)` or empty live attention topology is rejected,
and admission implies exact 5-tuple hardware-topology identity. -/
theorem spine_slab_topology_fingerprint_fail_closed
    (slabNg liveNg slabNs liveNs slabRecB liveRecB slabGbpt liveGbpt slabSbpt liveSbpt : Nat) :
    spineSlabTopologyFingerprintMatch
      slabNg liveNg slabNs liveNs slabRecB liveRecB slabGbpt liveGbpt slabSbpt liveSbpt = true ↔
    (slabNg = liveNg ∧ slabNs = liveNs ∧ liveNg + liveNs > 0 ∧
     slabRecB = liveRecB ∧ slabGbpt = liveGbpt ∧ slabSbpt = liveSbpt) := by
  unfold spineSlabTopologyFingerprintMatch
  simp only [Bool.and_eq_true, decide_eq_true_eq, and_assoc]

/-- Theorem SAC-32 (Constitutional Law 26/27/28 Pre-Ephemeral `mt-anchor` Spill Soundness):
Recurrent GDN `mt-anchor` spill rejects non-zero live reuse (never disturbs reusable live state),
non-prefix anchor tokens, wrapped SWA KV, or non-nominal / oversized slabs, and admission
guarantees exact `0-ULP` `[0..mtLen)` KV intactness + bounded Host-RAM footprint (`0 B` GPU). -/
theorem spine_slab_mt_anchor_spill_zero_ulp_sound
    (nominal liveOk ooppCompacted evictPending hasRecur : Bool)
    (ephTail : Nat) (mtSlotValid : Bool) (bestLiveReuse : Nat)
    (mtIsLivePrefix kvPrefixIntact : Bool)
    (mtLen liveKvLen mtLcp slabBytes maxSingleSlabBytes maxTotalHostBytes minToks minDiverge : Nat) :
    ((hasRecur = false ∨ ephTail = 0 ∨ mtSlotValid = false ∨ bestLiveReuse > 0 ∨
      mtIsLivePrefix = false ∨ kvPrefixIntact = false ∨ mtLen > liveKvLen) →
      spineSlabMtAnchorSpillAdmissible
        nominal liveOk ooppCompacted evictPending hasRecur ephTail mtSlotValid bestLiveReuse
        mtIsLivePrefix kvPrefixIntact mtLen liveKvLen mtLcp slabBytes maxSingleSlabBytes
        maxTotalHostBytes minToks minDiverge = false) ∧
    (spineSlabMtAnchorSpillAdmissible
        nominal liveOk ooppCompacted evictPending hasRecur ephTail mtSlotValid bestLiveReuse
        mtIsLivePrefix kvPrefixIntact mtLen liveKvLen mtLcp slabBytes maxSingleSlabBytes
        maxTotalHostBytes minToks minDiverge = true →
      hasRecur = true ∧ ephTail > 0 ∧ bestLiveReuse = 0 ∧
      mtIsLivePrefix = true ∧ kvPrefixIntact = true ∧ mtLen ≤ liveKvLen ∧
      mtLen ≥ minToks ∧ mtLen - mtLcp ≥ minDiverge ∧ slabBytes ≤ maxTotalHostBytes) := by
  constructor
  · intro hBad
    unfold spineSlabMtAnchorSpillAdmissible
    rcases hBad with hNr | hEz | hInv | hLive | hNoPfx | hWrap | hGt
    · simp [hNr]
    · simp [hEz]
    · simp [hInv]
    · have hNe : bestLiveReuse ≠ 0 := by omega
      simp [hNe]
    · simp [hNoPfx]
    · simp [hWrap]
    · have hNotLe : ¬ (mtLen ≤ liveKvLen) := by omega
      simp [hNotLe]
  · intro hOk
    unfold spineSlabMtAnchorSpillAdmissible at hOk
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hOk
    rcases hOk with ⟨⟨⟨⟨⟨⟨⟨hRec, hEph⟩, _⟩, hZero⟩, hPfx⟩, hKv⟩, hLe⟩, hSpill⟩
    unfold spineSlabSpillAdmissible at hSpill
    simp only [Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hSpill
    rcases hSpill with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨_, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, hMin⟩, hDiv⟩, _⟩, _⟩, hSb⟩, hTot⟩
    exact ⟨hRec, hEph, hZero, hPfx, hKv, hLe, hMin, by omega, by omega⟩

/-- Theorem SAC-33 (Quiescent One-Shot Pruner Body-Only Prewarm Upgrade):
Hot-path turns (`activeTurns > 0`), disabled pruner, or already-cached body-only templates
incur zero upgrade work (`false`). -/
theorem slot_prewarm_pruner_upgrade_quiescent_once
    (activeTurns : Nat) (prunerEnabled hasBodyOnlyCache : Bool) :
    slotPrewarmPrunerUpgradeNeeded activeTurns prunerEnabled hasBodyOnlyCache = true ↔
    (activeTurns = 0 ∧ prunerEnabled = true ∧ hasBodyOnlyCache = false) := by
  unfold slotPrewarmPrunerUpgradeNeeded
  cases prunerEnabled <;> cases hasBodyOnlyCache <;> simp

inductive Law28AnchorState where
  | idle
  | safeCertifiedAnchor
  | badTopologyByteDrift
  | badCrossTopologyMount
  | badLiveReuseDisturb
  | badWrappedKvAnchorSpill
  deriving DecidableEq, Repr

inductive Law28AnchorAction where
  | legacyAcceptDriftedSlab
  | legacyMountWrongTopology
  | legacyClobberLiveReuseForSpill
  | legacySpillWrappedSwaAnchor
  | safeCertifiedZeroDriftSpill
  | safeFingerprintVerifiedRestore
  deriving DecidableEq, Repr

def legacyLaw28StepRel : Law28AnchorState → Law28AnchorAction → Law28AnchorState → Prop
  | .idle, .legacyAcceptDriftedSlab,        .badTopologyByteDrift    => True
  | .idle, .legacyMountWrongTopology,       .badCrossTopologyMount   => True
  | .idle, .legacyClobberLiveReuseForSpill, .badLiveReuseDisturb     => True
  | .idle, .legacySpillWrappedSwaAnchor,    .badWrappedKvAnchorSpill => True
  | _, _, _ => False

def legacyLaw28Preds : Law28AnchorState → List (Law28AnchorAction × Law28AnchorState)
  | .badTopologyByteDrift    => [(.legacyAcceptDriftedSlab, .idle)]
  | .badCrossTopologyMount   => [(.legacyMountWrongTopology, .idle)]
  | .badLiveReuseDisturb     => [(.legacyClobberLiveReuseForSpill, .idle)]
  | .badWrappedKvAnchorSpill => [(.legacySpillWrappedSwaAnchor, .idle)]
  | _ => []

def legacyLaw28Sys : BackwardSystem Law28AnchorState Law28AnchorAction where
  isInit := fun s => decide (s = .idle)
  stepRel := legacyLaw28StepRel
  predecessors := legacyLaw28Preds
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [legacyLaw28Preds] at hMem
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial

def safeLaw28StepRel : Law28AnchorState → Law28AnchorAction → Law28AnchorState → Prop
  | .idle, .safeCertifiedZeroDriftSpill,    .safeCertifiedAnchor => True
  | .idle, .safeFingerprintVerifiedRestore, .safeCertifiedAnchor => True
  | _, _, _ => False

def safeLaw28Preds : Law28AnchorState → List (Law28AnchorAction × Law28AnchorState)
  | .safeCertifiedAnchor =>
      [(.safeCertifiedZeroDriftSpill, .idle),
       (.safeFingerprintVerifiedRestore, .idle)]
  | _ => []

def safeLaw28Sys : BackwardSystem Law28AnchorState Law28AnchorAction where
  isInit := fun s => decide (s = .idle)
  stepRel := safeLaw28StepRel
  predecessors := safeLaw28Preds
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [safeLaw28Preds] at hMem
    rcases hMem with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ <;> trivial

/-- Theorem SAC-34 (Kernel `BackwardSearch` Refutation & Safe Exhaustion for Law 28 & `mt-anchor`):
Constructively refutes byte-drifted capture, cross-topology mount, live-reuse disturbance,
and wrapped-SWA anchor spill under legacy transitions, and exhausts all 4 bad states under
the SSOT safe system (`0` reachable attacks). -/
theorem law28_anchor_backward_search_refutation_and_exhaustion :
    (∃ tr, backwardSearch legacyLaw28Sys [.badTopologyByteDrift] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyLaw28Sys [.badCrossTopologyMount] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyLaw28Sys [.badLiveReuseDisturb] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyLaw28Sys [.badWrappedKvAnchorSpill] 4 16 = .refuted tr) ∧
    backwardSearch safeLaw28Sys
      [.badTopologyByteDrift, .badCrossTopologyMount,
       .badLiveReuseDisturb, .badWrappedKvAnchorSpill] 4 16 = .exhausted 4 := by
  exact ⟨⟨{ initial := .idle, steps := [(.legacyAcceptDriftedSlab, .badTopologyByteDrift)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacyMountWrongTopology, .badCrossTopologyMount)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacyClobberLiveReuseForSpill, .badLiveReuseDisturb)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacySpillWrappedSwaAnchor, .badWrappedKvAnchorSpill)] }, rfl⟩,
         rfl⟩

-- ============================================================================
-- 9. Live Non-Prefix Stratum-Graph C4 & DReD Cone Soundness (`SAC-35..36`)
-- ============================================================================

/-- Mirrors `stratum-graph-cone-admissible?` (`std/algorithms/serving-acceleration-policy.ss`). -/
def stratumGraphConeAdmissible
    (nodeCount maxNodes : Nat) (cycleDetected missingRef : Bool)
    (survivingCount defeatedInCone : Nat) : Bool :=
  decide (maxNodes > 0) && decide (nodeCount > 0) && decide (nodeCount ≤ maxNodes) &&
  (!cycleDetected) && (!missingRef) &&
  decide (survivingCount > 0) && decide (survivingCount ≤ nodeCount) &&
  decide (defeatedInCone = 0)

/-- Mirrors `agent-shield-turns-projection-admissible?`. -/
def agentShieldTurnsProjectionAdmissible
    (shieldEnabled : Bool) (inMsgCount outCharLen spineCharLen : Nat) : Bool :=
  shieldEnabled && decide (inMsgCount > 0) && decide (outCharLen > 0) &&
  decide (spineCharLen ≤ outCharLen)

/-- Theorem SAC-35 (Live Stratum-Graph C4 & DReD Zero-Bleed Soundness):
Any cycle, missing reference, node overflow, empty surviving cone, or leaked defeated node
(`defeatedInCone > 0`) fails closed; admission guarantees `defeatedInCone = 0` (`0%` DReD bleed). -/
theorem stratum_graph_cone_dred_fail_closed
    (nodeCount maxNodes : Nat) (cycleDetected missingRef : Bool)
    (survivingCount defeatedInCone : Nat) :
    ((maxNodes = 0 ∨ nodeCount = 0 ∨ nodeCount > maxNodes ∨ cycleDetected = true ∨
      missingRef = true ∨ survivingCount = 0 ∨ survivingCount > nodeCount ∨ defeatedInCone > 0) →
      stratumGraphConeAdmissible nodeCount maxNodes cycleDetected missingRef survivingCount defeatedInCone = false) ∧
    (stratumGraphConeAdmissible nodeCount maxNodes cycleDetected missingRef survivingCount defeatedInCone = true →
      cycleDetected = false ∧ missingRef = false ∧
      survivingCount > 0 ∧ survivingCount ≤ maxNodes ∧ defeatedInCone = 0) := by
  constructor
  · intro hBad
    unfold stratumGraphConeAdmissible
    rcases hBad with rfl | rfl | hOv | rfl | rfl | rfl | hSub | hDef
    · simp
    · simp
    · have hN : ¬ (nodeCount ≤ maxNodes) := by omega
      simp [hN]
    · simp
    · simp
    · simp
    · have hN : ¬ (survivingCount ≤ nodeCount) := by omega
      simp [hN]
    · have hN : defeatedInCone ≠ 0 := by omega
      simp [hN]
  · intro hOk
    unfold stratumGraphConeAdmissible at hOk
    simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hOk
    rcases hOk with ⟨⟨⟨⟨⟨⟨⟨_, _⟩, hLe⟩, hCyc⟩, hMiss⟩, hPos⟩, hSub⟩, hZero⟩
    exact ⟨hCyc, hMiss, hPos, by omega, hZero⟩

/-- Theorem SAC-36 (Live C4 Agent Shield Turns Projection Soundness):
Disabled shield, empty input/output, or out-of-bounds immutable spine length fails closed. -/
theorem agent_shield_turns_projection_bounded
    (shieldEnabled : Bool) (inMsgCount outCharLen spineCharLen : Nat) :
    agentShieldTurnsProjectionAdmissible shieldEnabled inMsgCount outCharLen spineCharLen = true ↔
    (shieldEnabled = true ∧ inMsgCount > 0 ∧ outCharLen > 0 ∧ spineCharLen ≤ outCharLen) := by
  unfold agentShieldTurnsProjectionAdmissible
  cases shieldEnabled <;> simp [and_assoc]

end Kontinuum.LiveServingTapeAndSpineSlab
