/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Verification of Reusable Full-Wave Gambit SMP Worker Pool
and Overlapped Async Cross-Layer Cold-Ring Lookahead Prefetch.

Pure Shannon source-channel and thermodynamic conservation algebra:
  - Zero `sorry`, zero custom axioms, `-DwarningAsError=true`.
  - Constructive refutations accompany every critical concurrency and ABA guard.
-/

namespace BeyondTransformerEdvm.FullWaveSmpPoolAndAsyncLookahead

/-! ### Reusable Wave-Scoped SMP Worker Pool Algebra -/

structure SmpPoolState where
  configuredWorkers : Nat
  spawnedHelpers    : Nat
  dispatchEpoch     : Nat
  active            : Bool
  deriving DecidableEq, Repr

def createSmpPool (workers : Nat) : SmpPoolState :=
  { configuredWorkers := workers
    spawnedHelpers    := if workers > 1 then workers - 1 else 0
    dispatchEpoch     := 0
    active            := true }

def beginDispatch (p : SmpPoolState) : SmpPoolState :=
  { p with dispatchEpoch := p.dispatchEpoch + 1 }

def beginNDispatches : Nat -> SmpPoolState -> SmpPoolState
  | 0, p     => p
  | n + 1, p => beginNDispatches n (beginDispatch p)

theorem reusable_pool_spawns_constant_gen (p : SmpPoolState) (n : Nat) :
    (beginNDispatches n p).spawnedHelpers = p.spawnedHelpers := by
  induction n generalizing p with
  | zero => rfl
  | succ k ih =>
    simp [beginNDispatches, beginDispatch, ih]

theorem reusable_pool_spawns_constant (workers n : Nat) :
    (beginNDispatches n (createSmpPool workers)).spawnedHelpers =
      (createSmpPool workers).spawnedHelpers :=
  reusable_pool_spawns_constant_gen (createSmpPool workers) n

theorem reusable_pool_epoch_strictly_increases (p : SmpPoolState) :
    (beginDispatch p).dispatchEpoch > p.dispatchEpoch := by
  simp [beginDispatch]

theorem reusable_pool_epoch_after_n (p : SmpPoolState) (n : Nat) :
    (beginNDispatches n p).dispatchEpoch = p.dispatchEpoch + n := by
  induction n generalizing p with
  | zero => simp [beginNDispatches]
  | succ k ih =>
    simp [beginNDispatches, beginDispatch, ih]
    omega

def replyAccepted (curEpoch replyEpoch : Nat) (replyErr : Bool) : Bool :=
  decide (replyEpoch = curEpoch) && !replyErr

theorem stale_reply_rejected (curEpoch replyEpoch : Nat) (replyErr : Bool)
    (hStale : replyEpoch < curEpoch) :
    replyAccepted curEpoch replyEpoch replyErr = false := by
  have hNe : replyEpoch ≠ curEpoch := Nat.ne_of_lt hStale
  simp [replyAccepted, hNe]

theorem error_reply_rejected (curEpoch replyEpoch : Nat) :
    replyAccepted curEpoch replyEpoch true = false := by
  simp [replyAccepted]

/-! ### Disjoint-Sequence Full-Wave Determinism (0-ULP Commutativity) -/

def writeRowSlot {α : Type} (mem : Nat -> α) (rowIdx : Nat) (v : α) : Nat -> α :=
  fun k => if k = rowIdx then v else mem k

theorem disjoint_row_writes_commute {α : Type} (mem : Nat -> α)
    (r1 r2 : Nat) (v1 v2 : α) (hNe : r1 ≠ r2) :
    writeRowSlot (writeRowSlot mem r1 v1) r2 v2 =
    writeRowSlot (writeRowSlot mem r2 v2) r1 v1 := by
  funext x
  by_cases hx2 : x = r2
  · subst hx2
    have h21 : x ≠ r1 := Ne.symm hNe
    simp [writeRowSlot, h21]
  · by_cases hx1 : x = r1
    · subst hx1
      simp [writeRowSlot, hx2]
    · simp [writeRowSlot, hx1, hx2]

def activeWorkerDispatches (workers items : Nat) : Nat :=
  if workers <= 1 || items <= 1 then 0 else Nat.min (workers - 1) (items - 1)

theorem helper_dispatch_never_exceeds_spawned (workers items : Nat) :
    activeWorkerDispatches workers items <= (createSmpPool workers).spawnedHelpers := by
  unfold activeWorkerDispatches createSmpPool
  by_cases hw : workers <= 1
  · simp [hw]
  · have hwGt : workers > 1 := Nat.gt_of_not_le hw
    by_cases hi : items <= 1
    · simp [hw, hi]
    · simp [hw, hi, hwGt]
      exact Nat.min_le_left (workers - 1) (items - 1)

theorem helper_dispatch_never_exceeds_items (workers items : Nat) (hItems : items > 0) :
    activeWorkerDispatches workers items < items := by
  unfold activeWorkerDispatches
  by_cases hw : workers <= 1
  · simp [hw]; exact hItems
  · by_cases hi : items <= 1
    · simp [hw, hi]; exact hItems
    · simp [hw, hi]
      have hMin : Nat.min (workers - 1) (items - 1) <= items - 1 := Nat.min_le_right _ _
      omega

/-! ### Overlapped Async Cross-Layer Cold-Ring Lookahead Isolation & ABA Soundness -/

inductive CoexistRegime where
  | nominal
  | coexistTrim
  | pressureContract
  | criticalSurvival
  deriving DecidableEq, Repr

def canLaunchAsyncLookahead (regime : CoexistRegime) (exactLossless forceExact : Bool)
    (windowCap maxAdmit : Nat) (backingOpen : Bool) : Bool :=
  decide (regime = .nominal) &&
  (exactLossless || forceExact) &&
  decide (windowCap > 0) &&
  decide (maxAdmit > 0) &&
  backingOpen

theorem async_lookahead_zero_io_when_non_nominal (regime : CoexistRegime)
    (exactLossless forceExact backingOpen : Bool) (windowCap maxAdmit : Nat)
    (hNonNom : regime ≠ .nominal) :
    canLaunchAsyncLookahead regime exactLossless forceExact windowCap maxAdmit backingOpen = false := by
  simp [canLaunchAsyncLookahead, hNonNom]

theorem async_lookahead_zero_io_in_elastic_mode (regime : CoexistRegime)
    (backingOpen : Bool) (windowCap maxAdmit : Nat) :
    canLaunchAsyncLookahead regime false false windowCap maxAdmit backingOpen = false := by
  simp [canLaunchAsyncLookahead]

structure StagingBufferDomain where
  fgRingId       : Nat
  asyncRingId    : Nat
  windowSlotBase : Nat
  asyncStageBase : Nat
  deriving DecidableEq, Repr

def stagingDomainsDisjoint (d : StagingBufferDomain) : Bool :=
  decide (d.fgRingId ≠ d.asyncRingId) &&
  decide (d.windowSlotBase ≠ d.asyncStageBase)

structure AsyncStageReceipt where
  layer      : Nat
  eid        : Nat
  snapGen    : Nat
  snapSeal   : Nat
  sealOk     : Bool
  chunksRead : Nat
  deriving DecidableEq, Repr

structure LiveSlabMeta where
  generation : Nat
  sealU64    : Nat
  sealValid  : Bool
  hotPresent : Bool
  deriving DecidableEq, Repr

def canCommitAsyncStage (regime : CoexistRegime) (exactLossless forceExact : Bool)
    (slab : LiveSlabMeta) (rcpt : AsyncStageReceipt)
    (alreadyCached victimAdmitted : Bool) : Bool :=
  rcpt.sealOk &&
  decide (regime = .nominal) &&
  (exactLossless || forceExact) &&
  decide (slab.generation = rcpt.snapGen) &&
  decide (slab.sealU64 = rcpt.snapSeal) &&
  slab.sealValid &&
  !slab.hotPresent &&
  !alreadyCached &&
  victimAdmitted

theorem async_commit_rejects_aba_generation_drift (regime : CoexistRegime)
    (exactLossless forceExact alreadyCached victimAdmitted : Bool)
    (slab : LiveSlabMeta) (rcpt : AsyncStageReceipt)
    (hDrift : slab.generation ≠ rcpt.snapGen) :
    canCommitAsyncStage regime exactLossless forceExact slab rcpt alreadyCached victimAdmitted = false := by
  simp [canCommitAsyncStage, hDrift]

theorem async_commit_rejects_corrupt_seal (regime : CoexistRegime)
    (exactLossless forceExact alreadyCached victimAdmitted : Bool)
    (slab : LiveSlabMeta) (rcpt : AsyncStageReceipt)
    (hBad : rcpt.sealOk = false) :
    canCommitAsyncStage regime exactLossless forceExact slab rcpt alreadyCached victimAdmitted = false := by
  simp [canCommitAsyncStage, hBad]

theorem async_commit_rejects_midflight_pressure (regime : CoexistRegime)
    (exactLossless forceExact alreadyCached victimAdmitted : Bool)
    (slab : LiveSlabMeta) (rcpt : AsyncStageReceipt)
    (hNonNom : regime ≠ .nominal) :
    canCommitAsyncStage regime exactLossless forceExact slab rcpt alreadyCached victimAdmitted = false := by
  simp [canCommitAsyncStage, hNonNom]

theorem async_commit_rejects_already_hot_slab (regime : CoexistRegime)
    (exactLossless forceExact alreadyCached victimAdmitted : Bool)
    (slab : LiveSlabMeta) (rcpt : AsyncStageReceipt)
    (hHot : slab.hotPresent = true) :
    canCommitAsyncStage regime exactLossless forceExact slab rcpt alreadyCached victimAdmitted = false := by
  simp [canCommitAsyncStage, hHot]

def windowValidCountAfterCommit (validBefore wcap : Nat) (committed overwroteValid : Bool) : Nat :=
  if committed then
    if overwroteValid then validBefore else Nat.min wcap (validBefore + 1)
  else
    validBefore

theorem async_commit_preserves_window_capacity (validBefore wcap : Nat)
    (committed overwroteValid : Bool) (hInv : validBefore <= wcap) :
    windowValidCountAfterCommit validBefore wcap committed overwroteValid <= wcap := by
  unfold windowValidCountAfterCommit
  cases committed <;> cases overwroteValid <;> simp [hInv, Nat.min_le_left]

/-! ### Constructive Counterexample Refutations for Broken Guards -/

def buggyReplyAcceptedNoEpoch (_curEpoch _replyEpoch : Nat) (replyErr : Bool) : Bool :=
  !replyErr

theorem refute_reply_without_epoch_check :
    ∃ curEp repEp : Nat,
      repEp < curEp ∧
      replyAccepted curEp repEp false = false ∧
      buggyReplyAcceptedNoEpoch curEp repEp false = true := by
  refine ⟨2, 1, by omega, ?_, rfl⟩
  decide

def buggyCommitNoAba (rcpt : AsyncStageReceipt) : Bool :=
  rcpt.sealOk

theorem refute_async_commit_without_aba_guard :
    ∃ (slab : LiveSlabMeta) (rcpt : AsyncStageReceipt),
      slab.generation ≠ rcpt.snapGen ∧
      canCommitAsyncStage .nominal true false slab rcpt false true = false ∧
      buggyCommitNoAba rcpt = true := by
  refine ⟨{ generation := 5, sealU64 := 77, sealValid := true, hotPresent := false },
          { layer := 1, eid := 3, snapGen := 4, snapSeal := 77, sealOk := true, chunksRead := 2 },
          by decide, ?_, rfl⟩
  decide

def buggyLaunchNoRegimeGate (exactLossless : Bool) (windowCap : Nat) : Bool :=
  exactLossless && decide (windowCap > 0)

theorem refute_async_launch_without_regime_gate :
    ∃ (r : CoexistRegime),
      r ≠ .nominal ∧
      canLaunchAsyncLookahead r true false 4 2 true = false ∧
      buggyLaunchNoRegimeGate true 4 = true := by
  refine ⟨.pressureContract, by decide, ?_, rfl⟩
  decide

def buggyCommitNoSealCheck (slab : LiveSlabMeta) (rcpt : AsyncStageReceipt) : Bool :=
  decide (slab.generation = rcpt.snapGen) && !slab.hotPresent

theorem refute_async_commit_without_seal_check :
    ∃ (slab : LiveSlabMeta) (rcpt : AsyncStageReceipt),
      rcpt.sealOk = false ∧
      canCommitAsyncStage .nominal true false slab rcpt false true = false ∧
      buggyCommitNoSealCheck slab rcpt = true := by
  refine ⟨{ generation := 3, sealU64 := 99, sealValid := true, hotPresent := false },
          { layer := 2, eid := 1, snapGen := 3, snapSeal := 99, sealOk := false, chunksRead := 1 },
          rfl, ?_, rfl⟩
  decide

end BeyondTransformerEdvm.FullWaveSmpPoolAndAsyncLookahead
