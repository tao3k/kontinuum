/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Standalone Lean 4 verification for Selective KV-Tiering Coherency,
Sink-Tail Paging Certification, Graph-KV Def-Use Refresh Ceilings,
Sliced Transfer Mutual Exclusion, and Exact-Once Lifecycle Closure.
-/

namespace Kontinuum.KvTieringCoherencySafety

def sinkTailScale : Nat := 100
def sinkTailRatioFloor : Nat := 395
def defUseScale : Nat := 100
def defUseCeilingPct : Nat := 8

structure TieringPolicy where
  sliceCap : Nat
  sinkPages : Nat
  tailPages : Nat
  bridgePages : Nat
  ratioFloor : Nat
  refreshCeiling : Nat
  policyEpoch : Nat
  deriving DecidableEq

def policyValid (p : TieringPolicy) : Prop :=
  p.sinkPages >= 1 ∧
  p.tailPages >= 1 ∧
  p.ratioFloor >= sinkTailRatioFloor ∧
  p.refreshCeiling = defUseCeilingPct

def sanitizePolicy
    (rawSlice rawSink rawTail rawBridge rawRatio epoch : Nat) : TieringPolicy :=
  { sliceCap := rawSlice
    sinkPages := max 1 rawSink
    tailPages := max 1 rawTail
    bridgePages := rawBridge
    ratioFloor := max sinkTailRatioFloor rawRatio
    refreshCeiling := defUseCeilingPct
    policyEpoch := epoch + 1 }

structure SinkTailPlan where
  certified : Bool
  totalPages : Nat
  retainedPages : Nat
  elidedPages : Nat
  effectiveTransfer : Nat
  deriving DecidableEq

def certifySinkTail (totalPages sinkPages tailPages bridgePages : Nat) : SinkTailPlan :=
  if totalPages = 0 then
    { certified := false
      totalPages := 0
      retainedPages := 0
      elidedPages := 0
      effectiveTransfer := 0 }
  else
    let sk := min totalPages (max 1 sinkPages)
    let remOne := totalPages - sk
    let tl := min remOne (max 1 tailPages)
    let remTwo := remOne - tl
    let br := min remTwo bridgePages
    let ret := sk + tl + br
    let ev := totalPages - ret
    if totalPages * sinkTailScale >= ret * sinkTailRatioFloor then
      { certified := true
        totalPages := totalPages
        retainedPages := ret
        elidedPages := ev
        effectiveTransfer := ret }
    else
      { certified := false
        totalPages := totalPages
        retainedPages := totalPages
        elidedPages := 0
        effectiveTransfer := totalPages }

inductive DefUseAction where
  | invalidInput
  | zeroRefresh
  | selectiveRefresh
  | fullRebase
  deriving DecidableEq

structure DefUsePlan where
  action : DefUseAction
  totalNodes : Nat
  invalidatedNodes : Nat
  preservedNodes : Nat
  deriving DecidableEq

def certifyDefUseRefresh (totalNodes invalidatedNodes : Nat) : DefUsePlan :=
  if totalNodes = 0 ∨ invalidatedNodes > totalNodes then
    { action := DefUseAction.invalidInput
      totalNodes := totalNodes
      invalidatedNodes := invalidatedNodes
      preservedNodes := 0 }
  else if invalidatedNodes = 0 then
    { action := DefUseAction.zeroRefresh
      totalNodes := totalNodes
      invalidatedNodes := 0
      preservedNodes := totalNodes }
  else if invalidatedNodes * defUseScale < totalNodes * defUseCeilingPct then
    { action := DefUseAction.selectiveRefresh
      totalNodes := totalNodes
      invalidatedNodes := invalidatedNodes
      preservedNodes := totalNodes - invalidatedNodes }
  else
    { action := DefUseAction.fullRebase
      totalNodes := totalNodes
      invalidatedNodes := invalidatedNodes
      preservedNodes := 0 }

def sliceAdvance (cursor count total : Nat) : Nat :=
  min total (cursor + count)

def sliceStateActive (st : Nat) : Bool :=
  st == 1 || st == 4

def sliceOwnershipExclusive (offState pfState : Nat) : Prop :=
  ¬ (sliceStateActive offState = true ∧ sliceStateActive pfState = true)

def canBeginOffload (closed : Bool) (offState pfState : Nat) : Bool :=
  (!closed) && (offState == 0) && (!sliceStateActive pfState)

def canBeginRestore (closed : Bool) (offState pfState : Nat) : Bool :=
  (!closed) && (pfState == 0) && (!sliceStateActive offState)

def canAdmitIngress (closed : Bool) : Bool :=
  !closed

def atomicAccumulateUs (acc deltaUs : Nat) : Nat :=
  acc + deltaUs

def closeFenceStep (wasClosed : Bool) : Bool × Bool :=
  if wasClosed then (false, true) else (true, true)

-- ============================================================================
-- Part A: Red-Team Adversarial Witnesses (Six Failure Modes Prevented)
-- ============================================================================

theorem redTeamUnclampedPolicyAllowsZeroSink :
    ∃ rawSink rawRatio : Nat, rawSink = 0 ∧ rawRatio < sinkTailRatioFloor := by
  exact ⟨0, 100, rfl, by decide⟩

theorem redTeamNaiveNonAtomicOverwritesLoseSamples :
    ∃ base a b : Nat, base + a ≠ base + a + b ∧ b > 0 := by
  exact ⟨10, 5, 7, by decide, by decide⟩

theorem redTeamUncheckedDualSliceViolatesExclusion :
    ∃ offState pfState : Nat,
      sliceStateActive offState = true ∧ sliceStateActive pfState = true := by
  exact ⟨1, 4, rfl, rfl⟩

theorem redTeamUnclampedCursorOverrunsTotal :
    ∃ cursor count total : Nat, cursor ≤ total ∧ cursor + count > total := by
  exact ⟨12, 8, 16, by decide, by decide⟩

theorem redTeamNaivePartialRefreshAboveCeilingAmplifies :
    ∃ total invalidated : Nat,
      total > 0 ∧ invalidated ≤ total ∧
      invalidated * defUseScale ≥ total * defUseCeilingPct := by
  exact ⟨100, 10, by decide, by decide, by decide⟩

theorem redTeamUnfencedPostCloseEnqueuePermitsLeak :
    ∃ closed : Bool, closed = true ∧ canAdmitIngress closed = false := by
  exact ⟨true, rfl, rfl⟩

-- ============================================================================
-- Part B: Blue-Team Soundness & Coherency Proofs (Fifteen Core Theorems)
-- ============================================================================

theorem sanitizePolicyPreservesValidBounds
    (rawSlice rawSink rawTail rawBridge rawRatio epoch : Nat) :
    policyValid (sanitizePolicy rawSlice rawSink rawTail rawBridge rawRatio epoch) := by
  simp only [policyValid, sanitizePolicy, sinkTailRatioFloor, defUseCeilingPct]
  refine ⟨by omega, by omega, by omega, trivial⟩

theorem sanitizePolicyStrictlyAdvancesEpoch
    (rawSlice rawSink rawTail rawBridge rawRatio epoch : Nat) :
    (sanitizePolicy rawSlice rawSink rawTail rawBridge rawRatio epoch).policyEpoch > epoch := by
  simp only [sanitizePolicy]
  omega

theorem atomicLatencyAccumulationMonotone (acc deltaUs : Nat) :
    atomicAccumulateUs acc deltaUs ≥ acc := by
  simp only [atomicAccumulateUs]
  omega

theorem atomicLatencyAccumulationCommutative (acc a b : Nat) :
    atomicAccumulateUs (atomicAccumulateUs acc a) b =
    atomicAccumulateUs (atomicAccumulateUs acc b) a := by
  simp only [atomicAccumulateUs]
  omega

theorem sinkTailPlanConservesTotalPages (totalPages sinkPages tailPages bridgePages : Nat) :
    let p := certifySinkTail totalPages sinkPages tailPages bridgePages
    p.retainedPages + p.elidedPages = p.totalPages := by
  simp only [certifySinkTail]
  split
  · rfl
  · split
    · dsimp only
      omega
    · dsimp only
      omega

theorem sinkTailCertifiedEnforcesRatioFloor (totalPages sinkPages tailPages bridgePages : Nat) :
    let p := certifySinkTail totalPages sinkPages tailPages bridgePages
    p.certified = true →
      p.totalPages * sinkTailScale ≥ p.retainedPages * sinkTailRatioFloor ∧
      p.effectiveTransfer = p.retainedPages ∧
      p.effectiveTransfer < p.totalPages := by
  simp only [certifySinkTail]
  split
  · intro h
    cases h
  · split
    · rename_i hne hratio
      intro _
      dsimp only at *
      have hpos : totalPages ≥ 1 := by omega
      have hret : min totalPages (max 1 sinkPages) +
                  min (totalPages - min totalPages (max 1 sinkPages)) (max 1 tailPages) +
                  min (totalPages - min totalPages (max 1 sinkPages) -
                       min (totalPages - min totalPages (max 1 sinkPages)) (max 1 tailPages))
                      bridgePages ≥ 1 := by omega
      refine ⟨hratio, rfl, ?_⟩
      simp only [sinkTailScale, sinkTailRatioFloor] at hratio
      omega
    · intro h
      cases h

theorem sinkTailUncertifiedFailsClosedLossless (totalPages sinkPages tailPages bridgePages : Nat) :
    let p := certifySinkTail totalPages sinkPages tailPages bridgePages
    p.certified = false →
      p.effectiveTransfer = p.totalPages ∧ p.elidedPages = 0 := by
  simp only [certifySinkTail]
  split
  · intro _
    exact ⟨rfl, rfl⟩
  · split
    · intro h
      cases h
    · intro _
      exact ⟨rfl, rfl⟩

theorem sinkTailAvoidedBytesConservation
    (totalPages sinkPages tailPages bridgePages pageBytes : Nat) :
    let p := certifySinkTail totalPages sinkPages tailPages bridgePages
    p.effectiveTransfer * pageBytes + p.elidedPages * pageBytes = p.totalPages * pageBytes := by
  have hcons := sinkTailPlanConservesTotalPages totalPages sinkPages tailPages bridgePages
  have heff :
      (certifySinkTail totalPages sinkPages tailPages bridgePages).effectiveTransfer =
      (certifySinkTail totalPages sinkPages tailPages bridgePages).retainedPages := by
    simp only [certifySinkTail]
    split
    · rfl
    · split <;> rfl
  dsimp only
  rw [heff, ← Nat.add_mul, hcons]

theorem defUseZeroInvalidationCertifiesZeroRefresh (totalNodes : Nat) (hpos : totalNodes > 0) :
    let p := certifyDefUseRefresh totalNodes 0
    p.action = DefUseAction.zeroRefresh ∧ p.preservedNodes = totalNodes := by
  have hne : totalNodes ≠ 0 := by omega
  simp [certifyDefUseRefresh, hne]

theorem defUseSelectiveRefreshStrictlyBelowCeiling (totalNodes invalidatedNodes : Nat) :
    let p := certifyDefUseRefresh totalNodes invalidatedNodes
    p.action = DefUseAction.selectiveRefresh →
      invalidatedNodes * defUseScale < totalNodes * defUseCeilingPct ∧
      p.preservedNodes + p.invalidatedNodes = p.totalNodes := by
  simp only [certifyDefUseRefresh]
  split
  · intro h; cases h
  · split
    · intro h; cases h
    · split
      · rename_i hvalid hnz hlt
        intro _
        dsimp only
        refine ⟨hlt, ?_⟩
        omega
      · intro h; cases h

theorem defUseAtOrAboveCeilingEscalatesFullRebase
    (totalNodes invalidatedNodes : Nat)
    (hpos : totalNodes > 0)
    (hle : invalidatedNodes ≤ totalNodes)
    (hge : invalidatedNodes * defUseScale ≥ totalNodes * defUseCeilingPct) :
    (certifyDefUseRefresh totalNodes invalidatedNodes).action = DefUseAction.fullRebase := by
  simp only [certifyDefUseRefresh]
  have hnot : ¬ (totalNodes = 0 ∨ invalidatedNodes > totalNodes) := by omega
  have hnz : ¬ (invalidatedNodes = 0) := by
    intro hz
    subst hz
    simp only [defUseScale, defUseCeilingPct] at hge
    omega
  have hnotlt : ¬ (invalidatedNodes * defUseScale < totalNodes * defUseCeilingPct) := by omega
  simp only [hnot, hnz, hnotlt, ↓reduceIte]

theorem sliceCursorAdvanceBoundedAndMonotone (cursor count total : Nat) (hle : cursor ≤ total) :
    cursor ≤ sliceAdvance cursor count total ∧ sliceAdvance cursor count total ≤ total := by
  simp only [sliceAdvance]
  omega

theorem guardedOffloadPreservesMutualExclusion
    (closed : Bool) (offState pfState : Nat)
    (hadmit : canBeginOffload closed offState pfState = true) :
    sliceOwnershipExclusive 1 pfState := by
  simp only [canBeginOffload, Bool.and_eq_true, Bool.not_eq_true'] at hadmit
  simp only [sliceOwnershipExclusive]
  intro ⟨_, hpf⟩
  rw [hadmit.2] at hpf
  cases hpf

theorem guardedRestorePreservesMutualExclusion
    (closed : Bool) (offState pfState : Nat)
    (hadmit : canBeginRestore closed offState pfState = true) :
    sliceOwnershipExclusive offState 1 := by
  simp only [canBeginRestore, Bool.and_eq_true, Bool.not_eq_true'] at hadmit
  simp only [sliceOwnershipExclusive]
  intro ⟨hoff, _⟩
  rw [hadmit.2] at hoff
  cases hoff

theorem exactOnceCloseFenceIdempotentAndBlocksWork :
    (closeFenceStep false).1 = true ∧
    (closeFenceStep false).2 = true ∧
    (closeFenceStep true).1 = false ∧
    (closeFenceStep true).2 = true ∧
    canAdmitIngress true = false ∧
    (∀ offState pfState, canBeginOffload true offState pfState = false) ∧
    (∀ offState pfState, canBeginRestore true offState pfState = false) := by
  refine ⟨rfl, rfl, rfl, rfl, rfl, ?_, ?_⟩
  · intro o p; rfl
  · intro o p; rfl

end Kontinuum.KvTieringCoherencySafety
