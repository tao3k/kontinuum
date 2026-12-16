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
    4. `SAC-28a` (`radix-slab-spill-admissible?`) & `SAC-28b`
       (`radix-slab-restore-admissible?`): Constitutional Law 26/27 GPU-zero
       Host-RAM branch-divergence KV+GDN slab spill & 1-CB direct-to-live restore
       enforce nominal-pressure-only spill, Maxwell's Demon divergence & gain
       guards, bounded Host-RAM caps, strict `(slot, epoch)` isolation, and
       `0-ULP` recurrent GDN / SWA rewind safety (`[RED-NEG 97]`, `ZP-1c`).
    5. `SAC-29` (`natural-fork-trigger-b-join-separator`): `Trigger-B` mid-stream
       join separator emits `""` when `tailNl ≥ 2`, `"\n"` when `tailNl = 1`,
       and `"\n\n"` when `tailNl = 0`, preventing double blank lines (`\n\n\n\n`).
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

/-- Pure model of Law 26/27 `radix-slab-spill-admissible?` (`SAC-28a`). -/
def radixSlabSpillAdmissible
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

/-- Pure model of Law 26/27 `radix-slab-restore-admissible?` (`SAC-28b`). -/
def radixSlabRestoreAdmissible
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

/-! ## 4. Unbounded Universal Safety Theorems for Law 26/27 Host-RAM Slabs & Trigger-B Join (`SAC-28..30`) -/

/-- Theorem SAC-28a (Law 26/27 Branch-Divergence Spill Safety & Maxwell's Demon Guard):
`radixSlabSpillAdmissible` fails closed under non-nominal pressure, unaligned/compacted KV,
pending eviction, recurrent ephemeral-tail pollution (`hasRecur = true ∧ ephTail > 0`),
linear continuation (`liveKvLen < liveLcp + minDiverge`), or Host-RAM budget violation;
and whenever admitted, guarantees bounded Host-RAM (`slabBytes ≤ maxTotalBytes`),
genuine branch divergence, and zero recurrent ephemeral-tail waste. -/
theorem radix_slab_spill_bounded_and_divergent
    (nominal liveOk ooppCompacted evictPending hasRecur : Bool)
    (ephTail liveKvLen liveLcp slabBytes maxSingleBytes maxTotalBytes minToks minDiverge : Nat) :
    ((nominal = false ∨ liveOk = false ∨ ooppCompacted = true ∨ evictPending = true ∨
      (hasRecur = true ∧ ephTail > 0) ∨
      liveKvLen < minToks ∨ liveKvLen < liveLcp + minDiverge ∨
      slabBytes = 0 ∨ slabBytes > maxSingleBytes ∨ maxSingleBytes > maxTotalBytes) →
      radixSlabSpillAdmissible
        nominal liveOk ooppCompacted evictPending hasRecur ephTail
        liveKvLen liveLcp slabBytes maxSingleBytes maxTotalBytes minToks minDiverge = false) ∧
    (radixSlabSpillAdmissible
        nominal liveOk ooppCompacted evictPending hasRecur ephTail
        liveKvLen liveLcp slabBytes maxSingleBytes maxTotalBytes minToks minDiverge = true →
      nominal = true ∧ ooppCompacted = false ∧ evictPending = false ∧
      (hasRecur = false ∨ ephTail = 0) ∧
      liveKvLen ≥ liveLcp + minDiverge ∧ slabBytes ≤ maxTotalBytes) := by
  constructor
  · intro h
    unfold radixSlabSpillAdmissible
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
    unfold radixSlabSpillAdmissible at hAdmit
    simp only [Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hAdmit
    rcases hAdmit with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨hNom, _⟩, hComp⟩, hEv⟩, hRec⟩, _⟩, _⟩, _⟩, hDiv⟩, _⟩, _⟩, hSb⟩, hTot⟩
    exact ⟨hNom, hComp, hEv, hRec, hDiv, by omega⟩

/-- Theorem SAC-28b (Law 26/27 `0-ULP` Host-RAM Slab Restore Soundness & `[RED-NEG 97]` GDN Safety):
`radixSlabRestoreAdmissible` strictly rejects cross-slot/cross-epoch access, pending eviction,
non-improving restore (`lcpLen ≤ liveReuseLen`), full-prompt saturation (`lcpLen ≥ totalToks`),
ANY recurrent GDN rewind (`hasRecur = true ∧ lcpLen < slabLen`), and ANY non-rewindable SWA
tail rewind (`rewindable = false ∧ lcpLen < slabLen`). -/
theorem radix_slab_restore_isolated_and_zero_ulp_exact
    (reqSlot entrySlot reqEpoch entryEpoch : Nat)
    (evictPending hasRecur rewindable : Bool)
    (slabLen lcpLen liveReuseLen totalToks minRestoreToks : Nat) :
    ((reqSlot = 0 ∨ reqSlot ≠ entrySlot ∨ reqEpoch ≠ entryEpoch ∨ evictPending = true ∨
      lcpLen ≤ liveReuseLen ∨ lcpLen ≥ totalToks ∨ lcpLen > slabLen ∨
      (hasRecur = true ∧ lcpLen < slabLen) ∨ (rewindable = false ∧ lcpLen < slabLen)) →
      radixSlabRestoreAdmissible
        reqSlot entrySlot reqEpoch entryEpoch evictPending hasRecur rewindable
        slabLen lcpLen liveReuseLen totalToks minRestoreToks = false) ∧
    (radixSlabRestoreAdmissible
        reqSlot entrySlot reqEpoch entryEpoch evictPending hasRecur rewindable
        slabLen lcpLen liveReuseLen totalToks minRestoreToks = true →
      reqSlot = entrySlot ∧ reqEpoch = entryEpoch ∧ evictPending = false ∧
      lcpLen > liveReuseLen ∧ lcpLen < totalToks ∧
      (lcpLen = slabLen ∨ (hasRecur = false ∧ rewindable = true))) := by
  constructor
  · intro h
    unfold radixSlabRestoreAdmissible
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
    unfold radixSlabRestoreAdmissible at hAdmit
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

end Kontinuum.LiveServingTapeAndRadixLedger
