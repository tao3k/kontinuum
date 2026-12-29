import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Soundness & Constructive Refutation Suite for:
1. Session-Coherent Neural-Spine (`DFlash`) Context Resynchronization & Prefetch
   Epoch Fencing:
   - Separates shared GPU-resident `dflash-block-engine` weight storage from
     lightweight per-session ownership and telemetry (`0` weight reloads across
     HTTP sessions).
   - Classifies every turn entry `(sameOwner, extSynced, contig, dfBase, dfAbs,
     targetPos)` into one of four mutually exclusive actions (`noop`,
     `syncPrefill`, `rollbackPrefix`, `purgeReset`).
   - Proves universally that:
     (a) contiguous same-owner aligned turns with no external epoch shift execute
         `noop` (`0` GPU resync ops, `0` prefetch discards, preserving 1-CB async
         fused ground + prefetch continuity),
     (b) unsynced cross-session switches unconditionally execute `purgeReset`
         regardless of whether `targetPos < dfAbs`, `targetPos = dfAbs`, or
         `targetPos > dfAbs` (eliminating cross-session KV poisoning),
     (c) every turn entry establishes `activeOwner' = myOwner`,
         `dfBase' <= dfAbs' <= targetPos`, and fences stale prefetches
         (`prefetchValid' = false`) on every non-noop transition.
2. Margin-Adaptive Demand-Driven Competing-Root Compression:
   - Fully parametric on `(slotCap, desiredRoots, minRoots, primaryDepth,
     marginBps, compressMarginBps, nForks, enabled)` with zero hardcoded widths.
   - Only reclaims low-probability tail roots when `marginBps >= compressMarginBps`
     AND validated dark-slot neural forks exceed existing free slots, strictly
     preserving `2 <= minRoots <= effRoots <= desiredRoots`,
     `primaryDepth + (effRoots - 1) <= slotCap`, and full competing-root
     diversity whenever uncertainty holds or no neural forks are available.
-/

namespace BeyondTransformerEdvm.MconeSessionCoherentNeuralResyncSoundness

open LeanPoo.Verification

inductive ResyncAction where
  | noop
  | syncPrefill
  | rollbackPrefix
  | purgeReset
  deriving DecidableEq, Repr

structure ResyncState where
  activeOwner : Nat
  dfBase : Nat
  dfAbs : Nat
  prefetchValid : Bool
  resyncCount : Nat
  syncEpoch : Nat
  deriving DecidableEq, Repr

/-- Exact five-branch classifier for session-coherent `DFlash` turn resync. -/
def classifyResyncAction
    (sameOwner extSynced contig : Bool) (dfBase dfAbs targetPos : Nat) : ResyncAction :=
  if sameOwner && contig && decide (dfAbs = targetPos) && !extSynced then
    .noop
  else if !sameOwner && !extSynced then
    .purgeReset
  else if dfAbs < targetPos then
    .syncPrefill
  else if dfBase <= targetPos && targetPos <= dfAbs then
    .rollbackPrefix
  else
    .purgeReset

/-- Pure state transition corresponding to `mcone-neural-spine-sync-turn!`. -/
def applyResync
    (st : ResyncState) (myOwner targetPos : Nat)
    (extSynced contig : Bool) (groundedRows : Nat) : ResyncState :=
  let sameOwner := decide (st.activeOwner = myOwner)
  match classifyResyncAction sameOwner extSynced contig st.dfBase st.dfAbs targetPos with
  | .noop => st
  | .syncPrefill =>
      let newAbs := min targetPos (st.dfAbs + groundedRows)
      { activeOwner := myOwner
        dfBase := if st.dfBase <= newAbs then st.dfBase else 0
        dfAbs := newAbs
        prefetchValid := false
        resyncCount := st.resyncCount + 1
        syncEpoch := st.syncEpoch + 1 }
  | .rollbackPrefix =>
      { activeOwner := myOwner
        dfBase := st.dfBase
        dfAbs := targetPos
        prefetchValid := false
        resyncCount := st.resyncCount + 1
        syncEpoch := st.syncEpoch + 1 }
  | .purgeReset =>
      { activeOwner := myOwner
        dfBase := 0
        dfAbs := 0
        prefetchValid := false
        resyncCount := st.resyncCount + 1
        syncEpoch := st.syncEpoch + 1 }

/-- Contiguous same-owner aligned turns with no external epoch drift take the
    zero-work `noop` path, preserving 1-CB async prefetch continuity. -/
theorem resync_action_contiguous_coherent_noop
    (st : ResyncState) (myOwner targetPos groundedRows : Nat)
    (hOwner : st.activeOwner = myOwner)
    (hPos : st.dfAbs = targetPos) :
    classifyResyncAction true false true st.dfBase st.dfAbs targetPos = .noop /\
    applyResync st myOwner targetPos false true groundedRows = st := by
  have hCls : classifyResyncAction true false true st.dfBase st.dfAbs targetPos = .noop := by
    simp [classifyResyncAction, hPos]
  refine ⟨hCls, ?_⟩
  simp [applyResync, hOwner, hCls]

/-- Unsynced cross-session switches unconditionally purge stale prior-session KV
    and prefetch state, even when `targetPos > dfAbs` or `targetPos = dfAbs`. -/
theorem resync_action_cross_session_unsynced_purges
    (st : ResyncState) (myOwner targetPos groundedRows : Nat) (contig : Bool)
    (hDiff : st.activeOwner ≠ myOwner) :
    let st' := applyResync st myOwner targetPos false contig groundedRows
    classifyResyncAction false false contig st.dfBase st.dfAbs targetPos = .purgeReset /\
    st'.activeOwner = myOwner /\
    st'.dfBase = 0 /\
    st'.dfAbs = 0 /\
    st'.prefetchValid = false /\
    st'.resyncCount = st.resyncCount + 1 := by
  have hCls : classifyResyncAction false false contig st.dfBase st.dfAbs targetPos = .purgeReset := by
    simp [classifyResyncAction]
  have hDec : decide (st.activeOwner = myOwner) = false := decide_eq_false hDiff
  simp [applyResync, hDec, hCls]

/-- Fresh external prefill trailing-chunk sync (`dfAbs < targetPos`) grounds
    trailing rows without exceeding `targetPos` and fences stale prefetch. -/
theorem resync_action_fresh_prefill_syncs_trailing_rows
    (st : ResyncState) (myOwner targetPos groundedRows : Nat) (contig : Bool)
    (hLt : st.dfAbs < targetPos) :
    let st' := applyResync st myOwner targetPos true contig groundedRows
    classifyResyncAction (decide (st.activeOwner = myOwner)) true contig st.dfBase st.dfAbs targetPos = .syncPrefill /\
    st'.activeOwner = myOwner /\
    st'.dfAbs <= targetPos /\
    st'.dfBase <= st'.dfAbs /\
    st'.prefetchValid = false /\
    st'.resyncCount = st.resyncCount + 1 := by
  have hCls :
      classifyResyncAction (decide (st.activeOwner = myOwner)) true contig st.dfBase st.dfAbs targetPos =
      .syncPrefill := by
    simp [classifyResyncAction, hLt]
  refine ⟨hCls, ?_⟩
  simp [applyResync, hCls]
  refine ⟨Nat.min_le_left _ _, ?_⟩
  by_cases hB : st.dfBase <= min targetPos (st.dfAbs + groundedRows)
  · simp [hB]
  · simp [hB]

/-- Same-owner lineage rollback preserves valid prompt prefix `[dfBase..targetPos)`
    while trimming `[targetPos..dfAbs)` and fencing stale prefetch. -/
theorem resync_action_same_owner_prefix_rollback
    (st : ResyncState) (myOwner targetPos groundedRows : Nat) (contig : Bool)
    (hOwner : st.activeOwner = myOwner)
    (hBase : st.dfBase <= targetPos)
    (hLt : targetPos < st.dfAbs) :
    let st' := applyResync st myOwner targetPos false contig groundedRows
    classifyResyncAction true false contig st.dfBase st.dfAbs targetPos = .rollbackPrefix /\
    st'.activeOwner = myOwner /\
    st'.dfBase = st.dfBase /\
    st'.dfAbs = targetPos /\
    st'.prefetchValid = false /\
    st'.resyncCount = st.resyncCount + 1 := by
  have hNe : st.dfAbs ≠ targetPos := by omega
  have hNotLt : ¬ (st.dfAbs < targetPos) := by omega
  have hLe : targetPos <= st.dfAbs := by omega
  have hCls : classifyResyncAction true false contig st.dfBase st.dfAbs targetPos = .rollbackPrefix := by
    simp [classifyResyncAction, hNe, hNotLt, hBase, hLe]
  simp [applyResync, hOwner, hCls]

/-- Universal post-resync safety invariant across all four transition regimes. -/
theorem resync_post_state_universal_safety
    (st : ResyncState) (myOwner targetPos groundedRows : Nat)
    (extSynced contig : Bool)
    (hBaseLe : st.dfBase <= st.dfAbs) :
    let st' := applyResync st myOwner targetPos extSynced contig groundedRows
    let act := classifyResyncAction (decide (st.activeOwner = myOwner)) extSynced contig st.dfBase st.dfAbs targetPos
    st'.activeOwner = myOwner /\
    st'.dfBase <= st'.dfAbs /\
    st'.dfAbs <= targetPos /\
    (act ≠ .noop -> st'.prefetchValid = false /\ st'.resyncCount = st.resyncCount + 1 /\ st'.syncEpoch = st.syncEpoch + 1) := by
  dsimp only
  by_cases h1 : (decide (st.activeOwner = myOwner) && contig && decide (st.dfAbs = targetPos) && !extSynced) = true
  · have hCls : classifyResyncAction (decide (st.activeOwner = myOwner)) extSynced contig st.dfBase st.dfAbs targetPos = .noop := by
      simp [classifyResyncAction, h1]
    simp only [applyResync, hCls]
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h1
    refine ⟨h1.1.1.1, hBaseLe, by omega, ?_⟩
    intro hNe
    exact absurd rfl hNe
  · by_cases h2 : (!decide (st.activeOwner = myOwner) && !extSynced) = true
    · have hCls : classifyResyncAction (decide (st.activeOwner = myOwner)) extSynced contig st.dfBase st.dfAbs targetPos = .purgeReset := by
        simp [classifyResyncAction, h1, h2]
      simp [applyResync, hCls]
    · by_cases h3 : st.dfAbs < targetPos
      · have hCls : classifyResyncAction (decide (st.activeOwner = myOwner)) extSynced contig st.dfBase st.dfAbs targetPos = .syncPrefill := by
          simp [classifyResyncAction, h1, h2, h3]
        simp [applyResync, hCls]
        refine ⟨?_, Nat.min_le_left _ _⟩
        by_cases hB : st.dfBase <= min targetPos (st.dfAbs + groundedRows)
        · simp [hB]
        · simp [hB]
      · by_cases h4 : (decide (st.dfBase <= targetPos) && decide (targetPos <= st.dfAbs)) = true
        · have hCls : classifyResyncAction (decide (st.activeOwner = myOwner)) extSynced contig st.dfBase st.dfAbs targetPos = .rollbackPrefix := by
            simp only [classifyResyncAction, h1, h2, h3, ↓reduceIte]
            simp only [Bool.and_eq_true, decide_eq_true_eq] at h4
            simp [h4.1, h4.2]
          simp only [Bool.and_eq_true, decide_eq_true_eq] at h4
          simp [applyResync, hCls, h4.1]
        · have hCls : classifyResyncAction (decide (st.activeOwner = myOwner)) extSynced contig st.dfBase st.dfAbs targetPos = .purgeReset := by
            simp only [classifyResyncAction, h1, h2, h3, ↓reduceIte]
            have h4' : ¬ (st.dfBase <= targetPos /\ targetPos <= st.dfAbs) := by
              intro hAnd
              apply h4
              simp [hAnd.1, hAnd.2]
            simp [h4']
          simp [applyResync, hCls]

/-- Parametric margin-adaptive demand-driven competing-root width allocator
    (mirrors `mcone-adaptive-root-width` in `models/mtl-graph/features/mcone/neural-spine.ss`,
    zero hardcoded slot capacities or root counts). -/
def adaptiveRootWidth
    (desiredRoots minRoots slotCap primaryDepth marginBps compressMarginBps nForks : Nat)
    (enabled : Bool) : Nat :=
  if primaryDepth >= slotCap then
    minRoots
  else
    let availRoots := slotCap - primaryDepth + 1
    let maxFit := max minRoots (min desiredRoots availRoots)
    let freeDark := slotCap - primaryDepth - (maxFit - 1)
    if enabled && nForks > 0 && marginBps >= compressMarginBps && nForks > freeDark then
      let needed := nForks - freeDark
      max minRoots (maxFit - needed)
    else
      maxFit

/-- Universal envelope theorem for margin-adaptive competing-root compression:
    never drops below `minRoots >= 2`, never exceeds `desiredRoots`, and strictly
    fits `primaryDepth + (effK - 1) <= slotCap` for ALL geometries and policies. -/
theorem adaptive_root_width_universal_envelope
    (desiredRoots minRoots slotCap primaryDepth marginBps compressMarginBps nForks : Nat)
    (enabled : Bool)
    (hMin : 2 <= minRoots)
    (hOrder : minRoots <= desiredRoots)
    (hCap : primaryDepth + (minRoots - 1) <= slotCap) :
    let effK := adaptiveRootWidth desiredRoots minRoots slotCap primaryDepth marginBps compressMarginBps nForks enabled
    minRoots <= effK /\
    effK <= desiredRoots /\
    primaryDepth + (effK - 1) <= slotCap := by
  dsimp only
  unfold adaptiveRootWidth
  have hLt : ¬ (primaryDepth >= slotCap) := by omega
  simp only [hLt, ↓reduceIte]
  split <;> omega

/-- Full competing-root diversity is strictly preserved whenever margin is below
    threshold, neural forks are absent, or compression is disabled. -/
theorem adaptive_root_width_preserves_full_diversity_under_uncertainty
    (desiredRoots minRoots slotCap primaryDepth marginBps compressMarginBps nForks : Nat)
    (enabled : Bool)
    (hMin : 2 <= minRoots)
    (hCap : primaryDepth + (minRoots - 1) <= slotCap)
    (hGuard : enabled = false \/ nForks = 0 \/ marginBps < compressMarginBps) :
    adaptiveRootWidth desiredRoots minRoots slotCap primaryDepth marginBps compressMarginBps nForks enabled =
    max minRoots (min desiredRoots (slotCap - primaryDepth + 1)) := by
  unfold adaptiveRootWidth
  have hLt : ¬ (primaryDepth >= slotCap) := by omega
  simp only [hLt, ↓reduceIte]
  rcases hGuard with hDis | hZero | hLow
  · simp [hDis]
  · simp [hZero]
  · have hNotGe : ¬ (compressMarginBps <= marginBps) := by omega
    simp [hNotGe]

/-- Reclaimed competing-root slots are strictly demand-bounded by `nForks`, so
    every reclaimed slot is filled by a validated dark-slot neural fork. -/
theorem adaptive_root_width_reclaim_bounded_by_forks
    (desiredRoots minRoots slotCap primaryDepth marginBps compressMarginBps nForks : Nat)
    (enabled : Bool)
    (hMin : 2 <= minRoots)
    (hCap : primaryDepth + (minRoots - 1) <= slotCap) :
    let maxFit := max minRoots (min desiredRoots (slotCap - primaryDepth + 1))
    let effK := adaptiveRootWidth desiredRoots minRoots slotCap primaryDepth marginBps compressMarginBps nForks enabled
    effK <= maxFit /\ maxFit - effK <= nForks := by
  dsimp only
  unfold adaptiveRootWidth
  have hLt : ¬ (primaryDepth >= slotCap) := by omega
  simp only [hLt, ↓reduceIte]
  split <;> omega

/-- Concrete geometry witnesses across `8`-slot GDN (`D=5`, `D=6`) and `16`-slot Attention (`D=10`). -/
theorem adaptive_root_width_concrete_witnesses :
    adaptiveRootWidth 4 2 8 5 3200 2500 2 true = 2 /\
    adaptiveRootWidth 4 2 8 5 3200 2500 1 true = 3 /\
    adaptiveRootWidth 4 2 8 5 1800 2500 2 true = 4 /\
    adaptiveRootWidth 4 2 8 5 3200 2500 0 true = 4 /\
    adaptiveRootWidth 4 2 8 6 3200 2500 1 true = 2 /\
    adaptiveRootWidth 8 2 16 10 3200 2500 2 true = 5 := by
  decide

/-!
## Constructive Adversarial Refutations (`6/6` via `refuteOptimization_disproves`)
-/

structure ResyncAudit where
  sameOwner : Bool
  extSynced : Bool
  contig : Bool
  dfBase : Nat
  dfAbs : Nat
  targetPos : Nat
  action : ResyncAction
  postBase : Nat
  postAbs : Nat
  prePrefetchValid : Bool
  postPrefetchValid : Bool
  deriving DecidableEq, Repr

def resyncAuditValid (a : ResyncAudit) : Bool :=
  let expected := classifyResyncAction a.sameOwner a.extSynced a.contig a.dfBase a.dfAbs a.targetPos
  decide (a.action = expected) &&
  decide (a.postBase <= a.postAbs) &&
  decide (a.postAbs <= a.targetPos) &&
  (if a.action == .noop then decide (a.postPrefetchValid = a.prePrefetchValid)
   else decide (a.postPrefetchValid = false))

-- Refutation 1: Unsynced cross-session switch with `targetPos > dfAbs` taking `syncPrefill` instead of `purgeReset`.
def buggyUnsyncedCrossSessionSyncPrefill (a : ResyncAudit) : Bool :=
  let buggyAct :=
    if a.sameOwner && a.contig && decide (a.dfAbs = a.targetPos) && !a.extSynced then .noop
    else if a.dfAbs < a.targetPos then .syncPrefill
    else if !a.sameOwner && !a.extSynced then .purgeReset
    else if a.dfBase <= a.targetPos && a.targetPos <= a.dfAbs then .rollbackPrefix
    else .purgeReset
  decide (a.action = buggyAct) && decide (a.postBase <= a.postAbs) &&
  decide (a.postAbs <= a.targetPos) && decide (a.postPrefetchValid = false)

private def witnessUnsyncedCrossSession : ResyncAudit :=
  { sameOwner := false, extSynced := false, contig := false,
    dfBase := 0, dfAbs := 109, targetPos := 114,
    action := .syncPrefill, postBase := 0, postAbs := 114,
    prePrefetchValid := true, postPrefetchValid := false }

theorem refute_unsynced_cross_session_sync_prefill_poisons_kv :
    ¬ (∀ a : ResyncAudit,
        decide (buggyUnsyncedCrossSessionSyncPrefill a = resyncAuditValid a) = true) :=
  refuteOptimization_disproves [witnessUnsyncedCrossSession]
    resyncAuditValid buggyUnsyncedCrossSessionSyncPrefill
    (fun _ safe cand => decide (cand = safe)) witnessUnsyncedCrossSession (by decide)

-- Refutation 2: Ignoring `extSynced` on equal-pos contiguous fast path lets a shifted epoch pass as `noop`.
def buggyIgnoreExtSyncedOnEqualPos (a : ResyncAudit) : Bool :=
  let buggyAct :=
    if a.sameOwner && a.contig && decide (a.dfAbs = a.targetPos) then .noop
    else classifyResyncAction a.sameOwner a.extSynced a.contig a.dfBase a.dfAbs a.targetPos
  decide (a.action = buggyAct) && decide (a.postBase <= a.postAbs) &&
  decide (a.postAbs <= a.targetPos)

private def witnessExtSyncedEqualPos : ResyncAudit :=
  { sameOwner := true, extSynced := true, contig := true,
    dfBase := 0, dfAbs := 114, targetPos := 114,
    action := .noop, postBase := 0, postAbs := 114,
    prePrefetchValid := true, postPrefetchValid := true }

theorem refute_ignoring_ext_synced_flag_on_equal_pos :
    ¬ (∀ a : ResyncAudit,
        decide (buggyIgnoreExtSyncedOnEqualPos a = resyncAuditValid a) = true) :=
  refuteOptimization_disproves [witnessExtSyncedEqualPos]
    resyncAuditValid buggyIgnoreExtSyncedOnEqualPos
    (fun _ safe cand => decide (cand = safe)) witnessExtSyncedEqualPos (by decide)

-- Refutation 3: Unconditional prefetch drain on contiguous coherent `noop` breaks 1-CB async prefetch continuity.
def buggyDrainPrefetchOnNoop (a : ResyncAudit) : Bool :=
  let expected := classifyResyncAction a.sameOwner a.extSynced a.contig a.dfBase a.dfAbs a.targetPos
  decide (a.action = expected) && decide (a.postBase <= a.postAbs) &&
  decide (a.postAbs <= a.targetPos) && decide (a.postPrefetchValid = false)

private def witnessNoopDrainPrefetch : ResyncAudit :=
  { sameOwner := true, extSynced := false, contig := true,
    dfBase := 0, dfAbs := 123, targetPos := 123,
    action := .noop, postBase := 0, postAbs := 123,
    prePrefetchValid := true, postPrefetchValid := false }

theorem refute_unconditional_reset_breaks_contiguous_prefetch :
    ¬ (∀ a : ResyncAudit,
        decide (buggyDrainPrefetchOnNoop a = resyncAuditValid a) = true) :=
  refuteOptimization_disproves [witnessNoopDrainPrefetch]
    resyncAuditValid buggyDrainPrefetchOnNoop
    (fun _ safe cand => decide (cand = safe)) witnessNoopDrainPrefetch (by decide)

-- Refutation 4: Allowing `rollbackPrefix` when `targetPos < dfBase` corrupts `postBase <= postAbs`.
def buggyRollbackBelowBasePos (a : ResyncAudit) : Bool :=
  let buggyAct :=
    if a.sameOwner && a.contig && decide (a.dfAbs = a.targetPos) && !a.extSynced then .noop
    else if !a.sameOwner && !a.extSynced then .purgeReset
    else if a.dfAbs < a.targetPos then .syncPrefill
    else if a.targetPos <= a.dfAbs then .rollbackPrefix
    else .purgeReset
  decide (a.action = buggyAct) && decide (a.postAbs <= a.targetPos) &&
  decide (a.postPrefetchValid = false)

private def witnessRollbackBelowBase : ResyncAudit :=
  { sameOwner := true, extSynced := false, contig := false,
    dfBase := 64, dfAbs := 128, targetPos := 32,
    action := .rollbackPrefix, postBase := 64, postAbs := 32,
    prePrefetchValid := true, postPrefetchValid := false }

theorem refute_prefix_rollback_below_base_pos_corrupts_window :
    ¬ (∀ a : ResyncAudit,
        decide (buggyRollbackBelowBasePos a = resyncAuditValid a) = true) :=
  refuteOptimization_disproves [witnessRollbackBelowBase]
    resyncAuditValid buggyRollbackBelowBasePos
    (fun _ safe cand => decide (cand = safe)) witnessRollbackBelowBase (by decide)

structure AdaptiveRootAudit where
  desiredRoots : Nat
  minRoots : Nat
  slotCap : Nat
  primaryDepth : Nat
  marginBps : Nat
  compressMarginBps : Nat
  nForks : Nat
  enabled : Bool
  chosenK : Nat
  deriving DecidableEq, Repr

def adaptiveRootAuditValid (a : AdaptiveRootAudit) : Bool :=
  let expected := adaptiveRootWidth
    a.desiredRoots a.minRoots a.slotCap a.primaryDepth
    a.marginBps a.compressMarginBps a.nForks a.enabled
  decide (2 <= a.minRoots) &&
  decide (a.chosenK = expected) &&
  decide (a.minRoots <= a.chosenK) &&
  decide (a.chosenK <= a.desiredRoots) &&
  decide (a.primaryDepth + (a.chosenK - 1) <= a.slotCap)

-- Refutation 5: Compressing competing roots without `minRoots >= 2` floor collapses to `K = 1`.
def buggyUnflooredRootCompression (a : AdaptiveRootAudit) : Bool :=
  decide (a.chosenK >= 1) &&
  decide (a.chosenK <= a.desiredRoots) &&
  decide (a.primaryDepth + (a.chosenK - 1) <= a.slotCap)

private def witnessCollapsedSingleRoot : AdaptiveRootAudit :=
  { desiredRoots := 4, minRoots := 2, slotCap := 8, primaryDepth := 5,
    marginBps := 3200, compressMarginBps := 2500, nForks := 3, enabled := true,
    chosenK := 1 }

theorem refute_unfloored_root_compression_collapses_multi_root :
    ¬ (∀ a : AdaptiveRootAudit,
        decide (buggyUnflooredRootCompression a = adaptiveRootAuditValid a) = true) :=
  refuteOptimization_disproves [witnessCollapsedSingleRoot]
    adaptiveRootAuditValid buggyUnflooredRootCompression
    (fun _ safe cand => decide (cand = safe)) witnessCollapsedSingleRoot (by decide)

-- Refutation 6: Compressing competing roots without gating on `marginBps >= compressMarginBps`.
def buggyUngatedRootCompression (a : AdaptiveRootAudit) : Bool :=
  let buggyK := adaptiveRootWidth
    a.desiredRoots a.minRoots a.slotCap a.primaryDepth
    a.compressMarginBps a.compressMarginBps a.nForks a.enabled
  decide (2 <= a.minRoots) && decide (a.chosenK = buggyK)

private def witnessUncertainFrontierCompressed : AdaptiveRootAudit :=
  { desiredRoots := 4, minRoots := 2, slotCap := 8, primaryDepth := 5,
    marginBps := 900, compressMarginBps := 2500, nForks := 2, enabled := true,
    chosenK := 2 }

theorem refute_ungated_root_compression_starves_uncertain_frontier :
    ¬ (∀ a : AdaptiveRootAudit,
        decide (buggyUngatedRootCompression a = adaptiveRootAuditValid a) = true) :=
  refuteOptimization_disproves [witnessUncertainFrontierCompressed]
    adaptiveRootAuditValid buggyUngatedRootCompression
    (fun _ safe cand => decide (cand = safe)) witnessUncertainFrontierCompressed (by decide)

end BeyondTransformerEdvm.MconeSessionCoherentNeuralResyncSoundness
