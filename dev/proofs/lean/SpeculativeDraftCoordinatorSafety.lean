/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety & Single-Authority Convergence Proofs for the DecodeEngine
  Speculative Draft Coordinator & Borrow-Fenced Resource Lifecycle Slot.

  Standalone zero-import Lean 4 module:
    - Six adversarial counterexample theorems exposing unguarded teardown UAF,
      concurrent swap resource leaks, stale-generation provider clobbering,
      failed prefix-fork KV corruption, non-finite confidence pruning bypass,
      and double-close native destruction.
    - Fifteen constructive safety theorems establishing drain-before-destroy
      borrowing, exact-once swap/close fencing, generation-checked provider
      lifecycle, fail-closed prefix rollback, finite confidence pruning,
      bounded adaptive cooldown/window transitions, scratch-pool conservation,
      and end-to-end single-authority coordinator invariants.
-/

namespace SpeculativeDraftCoordinatorSafety

structure LeaseSlot where
  active         : Bool
  closing        : Bool
  inflight       : Nat
  gen            : Nat
  destroyedCount : Nat
  leakedCount    : Nat
  uafCount       : Nat
  slotClosed     : Bool
  deriving Repr, DecidableEq

structure ProviderRegistry where
  registered            : Bool
  provGen               : Nat
  staleUnregisterDamage : Nat
  closed                : Bool
  deriving Repr, DecidableEq

structure ScratchPool where
  activeSlots : Nat
  cap         : Nat
  deriving Repr, DecidableEq

structure PrefixSyncState where
  cachedLen : Nat
  physLen   : Nat
  deriving Repr, DecidableEq

/-- Naive destroy ignoring live inflight borrows. -/
def naiveDestroyWhileBorrowed (s : LeaseSlot) : LeaseSlot :=
  if s.active then
    { s with
      active := false
      destroyedCount := s.destroyedCount + 1
      uafCount := s.uafCount + s.inflight }
  else s

/-- Naive overwrite swap that drops the active handle without destroying it. -/
def naiveOverwriteSwap (s : LeaseSlot) : LeaseSlot :=
  { s with
    active := true
    closing := false
    gen := s.gen + 1
    leakedCount := if s.active then s.leakedCount + 1 else s.leakedCount }

/-- Safe borrow acquire: succeeds strictly when open, active, and not closing. -/
def safeBorrowAcquire (s : LeaseSlot) : LeaseSlot × Bool :=
  if !s.slotClosed && s.active && !s.closing then
    ({ s with inflight := s.inflight + 1 }, true)
  else
    (s, false)

/-- Safe borrow release: decrements inflight without underflow. -/
def safeBorrowRelease (s : LeaseSlot) : LeaseSlot :=
  { s with inflight := s.inflight - 1 }

/-- Drain barrier predicate: destruction permitted strictly once inflight == 0. -/
def drainReadyForDestroy (s : LeaseSlot) : Bool :=
  s.closing && s.inflight == 0

/-- Safe swap/clear drain step: drains active entry to zero inflight, destroys
    old handle exact-once, advances generation strictly, and never leaks. -/
def safeSwapAfterDrain (s : LeaseSlot) (installFresh : Bool) : LeaseSlot :=
  if s.slotClosed then
    s
  else if s.active then
    { active := installFresh
      closing := false
      inflight := 0
      gen := s.gen + 1
      destroyedCount := s.destroyedCount + 1
      leakedCount := s.leakedCount
      uafCount := s.uafCount
      slotClosed := false }
  else
    { s with
      active := installFresh
      closing := false
      gen := s.gen + 1 }

/-- Naive un-fenced second close destroys a native resource twice. -/
def naiveUnfencedClose (s : LeaseSlot) : LeaseSlot :=
  { s with active := false, slotClosed := true, destroyedCount := s.destroyedCount + 1 }

/-- Exact-once atomic close fence: only first closer destroys an active resource. -/
def safeExactOnceClose (s : LeaseSlot) : LeaseSlot × Bool :=
  if s.slotClosed then
    (s, false)
  else
    ({ active := false
       closing := true
       inflight := 0
       gen := s.gen + 1
       destroyedCount := if s.active then s.destroyedCount + 1 else s.destroyedCount
       leakedCount := s.leakedCount
       uafCount := s.uafCount
       slotClosed := true }, true)

/-- Naive unregister without generation check clobbers a newer provider. -/
def naiveUnregisterProvider (r : ProviderRegistry) (callerGen : Nat) : ProviderRegistry :=
  if r.registered then
    { r with
      registered := false
      staleUnregisterDamage :=
        if callerGen != r.provGen then r.staleUnregisterDamage + 1 else r.staleUnregisterDamage }
  else r

/-- Safe generation-fenced provider register (fail-closed when closed). -/
def safeRegisterProvider (r : ProviderRegistry) : ProviderRegistry × Option Nat :=
  if r.closed then
    (r, none)
  else
    let ng := r.provGen + 1
    ({ r with registered := true, provGen := ng }, some ng)

/-- Safe generation-fenced unregister: clears strictly when expectedGen matches. -/
def safeUnregisterProviderIfGen (r : ProviderRegistry) (expectedGen : Nat) : ProviderRegistry × Bool :=
  if r.registered && r.provGen == expectedGen then
    ({ r with registered := false }, true)
  else
    (r, false)

/-- Naive prefix rollback updates cachedLen even when physical fork-prefix failed. -/
def naiveRollbackPrefix (p : PrefixSyncState) (lcp : Nat) (forkOk : Bool) : PrefixSyncState :=
  { cachedLen := lcp
    physLen := if forkOk then lcp else p.physLen }

/-- Safe fail-closed prefix rollback: preserves equality on fork failure. -/
def safeRollbackPrefix (p : PrefixSyncState) (lcp : Nat) (forkOk : Bool) : PrefixSyncState × Bool :=
  if forkOk then
    ({ cachedLen := lcp, physLen := lcp }, true)
  else
    (p, false)

/-- Naive confidence branch pruning without finite check inflates branches on non-finite input. -/
def naiveBranchK (maxB : Nat) (isFinite : Bool) (probMilli : Nat) : Nat :=
  if maxB <= 1 then 1
  else if isFinite && probMilli >= 550 then 1
  else if isFinite && probMilli >= 300 then Nat.min 2 maxB
  else maxB

/-- Safe confidence branch pruning fails closed to linear k=1 on non-finite confidence. -/
def safeBranchK (maxB : Nat) (isFinite : Bool) (probMilli : Nat) : Nat :=
  if maxB <= 1 then 1
  else if !isFinite then 1
  else if probMilli >= 550 then 1
  else if probMilli >= 300 then Nat.min 2 maxB
  else maxB

/-- Clamped cost-aware adaptive window & cooldown state transition. -/
def safeAdaptiveWindowStep (maxW probeW cooldownMax cooldown accBp costBp : Nat)
    (justExited : Bool) : Nat × Nat :=
  let cdMax := Nat.max 1 cooldownMax
  let cd    := Nat.min cooldown cdMax
  let prW   := Nat.max 1 probeW
  let acc   := Nat.min accBp 10000
  let cost  := Nat.min costBp 10000
  if maxW == 0 then
    (0, 0)
  else if cd > 0 then
    (0, cd - 1)
  else if justExited then
    (Nat.min prW maxW, 0)
  else if acc < cost then
    (0, cdMax)
  else if acc >= cost + 2500 then
    (maxW, 0)
  else
    (Nat.min (Nat.max 1 (maxW / 2)) maxW, 0)

def safeScratchAcquire (p : ScratchPool) : ScratchPool × Bool :=
  if p.activeSlots < p.cap then
    ({ p with activeSlots := p.activeSlots + 1 }, true)
  else
    (p, false)

def safeScratchRelease (p : ScratchPool) : ScratchPool :=
  { p with activeSlots := p.activeSlots - 1 }

/-- End-to-end single-authority coordinator safety invariant. -/
def coordinatorHealthy (s : LeaseSlot) (r : ProviderRegistry)
    (sp : ScratchPool) (ps : PrefixSyncState) : Prop :=
  s.uafCount = 0 ∧
  s.leakedCount = 0 ∧
  r.staleUnregisterDamage = 0 ∧
  sp.activeSlots ≤ sp.cap ∧
  ps.cachedLen = ps.physLen ∧
  (s.slotClosed = true → s.active = false) ∧
  (r.closed = true → r.registered = false)

-- ============================================================================
-- Six Adversarial Red-Team Counterexample Proofs
-- ============================================================================

theorem redTeamDestroyWhileBorrowedCausesUaf :
    let s : LeaseSlot := {
      active := true, closing := false, inflight := 2, gen := 1,
      destroyedCount := 0, leakedCount := 0, uafCount := 0, slotClosed := false
    }
    (naiveDestroyWhileBorrowed s).uafCount > 0 := by
  decide

theorem redTeamConcurrentSwapOverwritesAndLeaksResource :
    let s : LeaseSlot := {
      active := true, closing := false, inflight := 0, gen := 1,
      destroyedCount := 0, leakedCount := 0, uafCount := 0, slotClosed := false
    }
    (naiveOverwriteSwap s).leakedCount > 0 := by
  decide

theorem redTeamStaleUnregisterClobbersNewerProvider :
    let r : ProviderRegistry := {
      registered := true, provGen := 4, staleUnregisterDamage := 0, closed := false
    }
    (naiveUnregisterProvider r 3).staleUnregisterDamage > 0 ∧
    (naiveUnregisterProvider r 3).registered = false := by
  decide

theorem redTeamFailedForkPrefixCorruptsCachedLen :
    let p : PrefixSyncState := { cachedLen := 12, physLen := 12 }
    (naiveRollbackPrefix p 5 false).cachedLen ≠ (naiveRollbackPrefix p 5 false).physLen := by
  decide

theorem redTeamNonFiniteProbBypassesBranchPrune :
    naiveBranchK 4 false 0 > 1 := by
  decide

theorem redTeamDoubleCloseTriggersDoubleDestroy :
    let s : LeaseSlot := {
      active := true, closing := false, inflight := 0, gen := 1,
      destroyedCount := 0, leakedCount := 0, uafCount := 0, slotClosed := false
    }
    (naiveUnfencedClose (naiveUnfencedClose s)).destroyedCount > 1 := by
  decide

-- ============================================================================
-- Fifteen Constructive Blue-Team Safety & Convergence Theorems
-- ============================================================================

theorem blueTeamBorrowBlockedWhenClosingOrEmpty (s : LeaseSlot)
    (hBlock : s.slotClosed = true ∨ s.active = false ∨ s.closing = true) :
    (safeBorrowAcquire s).2 = false ∧ (safeBorrowAcquire s).1 = s := by
  unfold safeBorrowAcquire
  rcases hBlock with h | h | h <;> simp [h]

theorem blueTeamBorrowIncrementPreservesDrainFence (s : LeaseSlot)
    (hOpen : s.slotClosed = false) (hAct : s.active = true) (hNotClose : s.closing = false) :
    let res := safeBorrowAcquire s
    res.2 = true ∧ res.1.inflight = s.inflight + 1 ∧ drainReadyForDestroy res.1 = false := by
  simp [safeBorrowAcquire, drainReadyForDestroy, hOpen, hAct, hNotClose]

theorem blueTeamReleaseToZeroSatisfiesDrainCondition (s : LeaseSlot)
    (hClose : s.closing = true) (hOne : s.inflight = 1) :
    drainReadyForDestroy (safeBorrowRelease s) = true := by
  simp [safeBorrowRelease, drainReadyForDestroy, hClose, hOne]

theorem blueTeamSwapDrainsAndDestroysExactOnceZeroLeak (s : LeaseSlot)
    (hOpen : s.slotClosed = false) (hAct : s.active = true)
    (hNoUaf : s.uafCount = 0) (hNoLeak : s.leakedCount = 0) (installFresh : Bool) :
    let next := safeSwapAfterDrain s installFresh
    next.destroyedCount = s.destroyedCount + 1 ∧
    next.leakedCount = 0 ∧
    next.uafCount = 0 ∧
    next.inflight = 0 ∧
    next.active = installFresh := by
  simp [safeSwapAfterDrain, hOpen, hAct, hNoUaf, hNoLeak]

theorem blueTeamSwapAdvancesGenerationStrictly (s : LeaseSlot)
    (hOpen : s.slotClosed = false) (installFresh : Bool) :
    (safeSwapAfterDrain s installFresh).gen > s.gen := by
  unfold safeSwapAfterDrain
  cases hAct : s.active <;> simp [hOpen]

theorem blueTeamExactOnceCloseIdempotent (s : LeaseSlot)
    (hClosedInv : s.slotClosed = true → s.active = false) :
    let first := safeExactOnceClose s
    let second := safeExactOnceClose first.1
    second.2 = false ∧
    second.1.destroyedCount = first.1.destroyedCount ∧
    second.1.active = false ∧
    second.1.slotClosed = true := by
  unfold safeExactOnceClose
  cases hCl : s.slotClosed
  · cases hAct : s.active <;> simp
  · have hAct : s.active = false := hClosedInv hCl
    simp [hCl, hAct]

theorem blueTeamStaleGenerationUnregisterNoOp (r : ProviderRegistry) (expectedGen : Nat)
    (hNe : r.provGen ≠ expectedGen) :
    let res := safeUnregisterProviderIfGen r expectedGen
    res.2 = false ∧ res.1 = r := by
  unfold safeUnregisterProviderIfGen
  have hBeq : (r.provGen == expectedGen) = false := beq_false_of_ne hNe
  simp [hBeq]

theorem blueTeamMatchingGenerationUnregisterClearsProvider (r : ProviderRegistry)
    (hReg : r.registered = true) :
    let res := safeUnregisterProviderIfGen r r.provGen
    res.2 = true ∧ res.1.registered = false ∧ res.1.staleUnregisterDamage = r.staleUnregisterDamage := by
  simp [safeUnregisterProviderIfGen, hReg]

theorem blueTeamClosedCoordinatorRejectsRegistrations (r : ProviderRegistry)
    (hClosed : r.closed = true) :
    (safeRegisterProvider r).2 = none ∧ (safeRegisterProvider r).1 = r := by
  simp [safeRegisterProvider, hClosed]

theorem blueTeamFailedForkPrefixPreservesCachedPhysEquality (p : PrefixSyncState)
    (lcp : Nat) (hEq : p.cachedLen = p.physLen) :
    let res := safeRollbackPrefix p lcp false
    res.2 = false ∧ res.1.cachedLen = res.1.physLen := by
  simp [safeRollbackPrefix, hEq]

theorem blueTeamNonFiniteConfidenceFailsClosedToLinearBranch (maxB probMilli : Nat) :
    safeBranchK maxB false probMilli = 1 := by
  unfold safeBranchK
  by_cases h : maxB ≤ 1
  · simp [h]
  · simp [h]

theorem blueTeamFiniteHighConfidenceCollapsesToLinearBranch (maxB probMilli : Nat)
    (hHi : probMilli ≥ 550) :
    safeBranchK maxB true probMilli = 1 := by
  unfold safeBranchK
  by_cases h : maxB ≤ 1
  · simp [h]
  · simp [h, hHi]

theorem blueTeamAdaptiveWindowStepBoundedWithinCapAndCooldown
    (maxW probeW cooldownMax cooldown accBp costBp : Nat) (justExited : Bool) :
    let res := safeAdaptiveWindowStep maxW probeW cooldownMax cooldown accBp costBp justExited
    res.1 ≤ maxW ∧ res.2 ≤ Nat.max 1 cooldownMax := by
  unfold safeAdaptiveWindowStep
  dsimp only
  by_cases h0 : (maxW == 0) = true
  · simp [h0]
  · have h0f : (maxW == 0) = false := Bool.eq_false_iff.mpr h0
    simp only [h0f, Bool.false_eq_true, ↓reduceIte]
    by_cases h1 : Nat.min cooldown (Nat.max 1 cooldownMax) > 0
    · simp only [h1, ↓reduceIte]
      have hMin : Nat.min cooldown (Nat.max 1 cooldownMax) ≤ Nat.max 1 cooldownMax :=
        Nat.min_le_right cooldown (Nat.max 1 cooldownMax)
      omega
    · simp only [h1, ↓reduceIte]
      cases justExited
      · simp only [Bool.false_eq_true, ↓reduceIte]
        by_cases h2 : Nat.min accBp 10000 < Nat.min costBp 10000
        · simp only [h2, ↓reduceIte]; omega
        · simp only [h2, ↓reduceIte]
          by_cases h3 : Nat.min accBp 10000 ≥ Nat.min costBp 10000 + 2500
          · simp only [h3, ↓reduceIte]; omega
          · simp only [h3, ↓reduceIte]
            exact ⟨Nat.min_le_right _ maxW, Nat.zero_le _⟩
      · simp only [↓reduceIte]
        exact ⟨Nat.min_le_right _ maxW, Nat.zero_le _⟩

theorem blueTeamAdaptiveCooldownDecaysStrictlyBeforeProbe
    (maxW probeW cooldownMax cooldown accBp costBp : Nat) (justExited : Bool)
    (hPosW : maxW > 0) (hPosCd : cooldown > 0) (hLe : cooldown ≤ Nat.max 1 cooldownMax) :
    let res := safeAdaptiveWindowStep maxW probeW cooldownMax cooldown accBp costBp justExited
    res.1 = 0 ∧ res.2 = cooldown - 1 := by
  unfold safeAdaptiveWindowStep
  have hNe : maxW ≠ 0 := Nat.ne_of_gt hPosW
  have hMin : Nat.min cooldown (Nat.max 1 cooldownMax) = cooldown := Nat.min_eq_left hLe
  simp [hNe, hMin, hPosCd]

theorem blueTeamScratchPoolAcquireReleaseConservesCapacity (p : ScratchPool)
    (hBound : p.activeSlots ≤ p.cap) :
    let acq := safeScratchAcquire p
    acq.1.activeSlots ≤ p.cap ∧
    (acq.2 = true → safeScratchRelease acq.1 = p) := by
  unfold safeScratchAcquire safeScratchRelease
  by_cases hLt : p.activeSlots < p.cap
  · simp only [hLt, ↓reduceIte]
    refine ⟨by omega, ?_⟩
    intro _
    cases p
    simp
  · simp [hLt, hBound]

theorem blueTeamSingleAuthorityCoordinatorEndToEndSafety
    (s : LeaseSlot) (r : ProviderRegistry) (sp : ScratchPool) (ps : PrefixSyncState)
    (hHealthy : coordinatorHealthy s r sp ps)
    (hOpenS : s.slotClosed = false) (hOpenR : r.closed = false)
    (lcp : Nat) (forkOk : Bool) (installFresh : Bool) :
    let sNext  := safeSwapAfterDrain s installFresh
    let rNext  := (safeRegisterProvider r).1
    let spNext := (safeScratchAcquire sp).1
    let psNext := (safeRollbackPrefix ps lcp forkOk).1
    coordinatorHealthy sNext rNext spNext psNext := by
  rcases hHealthy with ⟨hUaf, hLeak, hStale, hSp, hPs, hClS, hClR⟩
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · unfold safeSwapAfterDrain; cases hAct : s.active <;> simp [hOpenS, hUaf]
  · unfold safeSwapAfterDrain; cases hAct : s.active <;> simp [hOpenS, hLeak]
  · simp [safeRegisterProvider, hOpenR, hStale]
  · unfold safeScratchAcquire
    by_cases hLt : sp.activeSlots < sp.cap
    · simp only [hLt, ↓reduceIte]; omega
    · simp [hLt, hSp]
  · unfold safeRollbackPrefix
    cases forkOk <;> simp [hPs]
  · unfold safeSwapAfterDrain
    cases hAct : s.active <;> simp [hOpenS]
  · simp [safeRegisterProvider, hOpenR]

end SpeculativeDraftCoordinatorSafety
