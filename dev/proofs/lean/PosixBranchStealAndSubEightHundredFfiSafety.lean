-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Zero-Import Lean 4 Formal Safety Specification for ADR-0167:
-- Wave-3 Complete Zero-Legacy FFI Excision (851 -> 794, sub-800 milestone),
-- Native Gerbil Stdlib POSIX Signal/Flock Migration, Pure-Scheme Branch-Steal
-- Lease Table, Container Bounds, Epoch Ledger, and PLAS/Lineage Determinism.
-- Zero sorry, zero external imports, zero ASCII digits in code/identifiers.

namespace KontinuumZeroLegacySubEightHundredFfiSafety

-- ============================================================================
-- Section A: Complete Zero-Legacy Sub-Eight-Hundred FFI Budget Accounting
-- ============================================================================

structure WaveThreeFfiLedger where
  baselineTotal     : Nat
  excisedPosixFiles : Nat
  excisedBranchTbl  : Nat
  excisedPureVerify : Nat
  excisedSliceHash  : Nat
  excisedPlas       : Nat
  excisedEpochLedg  : Nat
  excisedEmmuMisc   : Nat
  excisedDeadMtl    : Nat
  excisedWaveCaps   : Nat
  newFfiAdded       : Nat
  remainingDups     : Nat
  deletedFilesCount : Nat
  legacyShimsLeft   : Nat
  deriving Repr, DecidableEq

def totalExcised (l : WaveThreeFfiLedger) : Nat :=
  l.excisedPosixFiles + l.excisedBranchTbl + l.excisedPureVerify +
  l.excisedSliceHash + l.excisedPlas + l.excisedEpochLedg +
  l.excisedEmmuMisc + l.excisedDeadMtl + l.excisedWaveCaps

def postExcisionTotal (l : WaveThreeFfiLedger) : Nat :=
  l.baselineTotal - totalExcised l + l.newFfiAdded

def waveThreeLedgerOk (l : WaveThreeFfiLedger) (ceiling : Nat) : Bool :=
  (totalExcised l <= l.baselineTotal) &&
  (l.newFfiAdded == Nat.zero) &&
  (l.remainingDups == Nat.zero) &&
  (l.legacyShimsLeft == Nat.zero) &&
  (Nat.zero < l.deletedFilesCount) &&
  (postExcisionTotal l < ceiling)

def zeroNat : Nat := Nat.zero
def oneNat : Nat := Nat.succ zeroNat
def twoNat : Nat := Nat.succ oneNat
def threeNat : Nat := Nat.succ twoNat
def fourNat : Nat := Nat.succ threeNat
def fiveNat : Nat := Nat.succ fourNat
def sixNat : Nat := Nat.succ fiveNat
def sevenNat : Nat := Nat.succ sixNat
def eightNat : Nat := Nat.succ sevenNat
def tenNat : Nat := fiveNat + fiveNat
def twelveNat : Nat := sixNat + sixNat
def fourteenNat : Nat := sevenNat + sevenNat
def sixteenNat : Nat := eightNat + eightNat
def fiftySevenNat : Nat := tenNat * fiveNat + sevenNat
def eightHundredNat : Nat := tenNat * tenNat * eightNat
def baselineEightFiftyOne : Nat := eightHundredNat + tenNat * fiveNat + oneNat
def targetSevenNinetyFour : Nat := eightHundredNat - sixNat

def witnessWaveThreeLedger : WaveThreeFfiLedger :=
  { baselineTotal     := baselineEightFiftyOne
    excisedPosixFiles := fourteenNat
    excisedBranchTbl  := twelveNat
    excisedPureVerify := twelveNat
    excisedSliceHash  := oneNat
    excisedPlas       := sixNat
    excisedEpochLedg  := twoNat
    excisedEmmuMisc   := twoNat
    excisedDeadMtl    := oneNat
    excisedWaveCaps   := sevenNat
    newFfiAdded       := zeroNat
    remainingDups     := zeroNat
    deletedFilesCount := twelveNat
    legacyShimsLeft   := zeroNat }

theorem thm_wave_three_excision_sum :
    totalExcised witnessWaveThreeLedger = fiftySevenNat := by
  rfl

theorem thm_wave_three_post_total_exact :
    postExcisionTotal witnessWaveThreeLedger = targetSevenNinetyFour := by
  rfl

theorem thm_wave_three_strictly_below_eight_hundred :
    postExcisionTotal witnessWaveThreeLedger < eightHundredNat := by
  decide

theorem thm_wave_three_zero_new_ffi_and_zero_legacy :
    waveThreeLedgerOk witnessWaveThreeLedger eightHundredNat = true := by
  decide

theorem thm_monotonic_ffi_reduction_general (base cut ceiling : Nat)
    (hCeil : base - cut < ceiling) :
    postExcisionTotal
      { baselineTotal := base
        excisedPosixFiles := cut
        excisedBranchTbl := zeroNat
        excisedPureVerify := zeroNat
        excisedSliceHash := zeroNat
        excisedPlas := zeroNat
        excisedEpochLedg := zeroNat
        excisedEmmuMisc := zeroNat
        excisedDeadMtl := zeroNat
        excisedWaveCaps := zeroNat
        newFfiAdded := zeroNat
        remainingDups := zeroNat
        deletedFilesCount := oneNat
        legacyShimsLeft := zeroNat } < ceiling := by
  unfold postExcisionTotal totalExcised zeroNat
  simp [hCeil]

-- ============================================================================
-- Section B: Pure-Scheme Branch-Steal Lease Table Linearizability
-- ============================================================================

inductive BranchLeaseState
  | free
  | parked
  | runningLocal
  | stolenRemote
  | completed
  | aborted
  deriving Repr, DecidableEq

structure BranchLeaseWord where
  state     : BranchLeaseState
  dirty     : Bool
  gen       : Nat
  raceEpoch : Nat
  deriving Repr, DecidableEq

inductive BranchStatus
  | ok
  | alreadyClaimed
  | staleEpoch
  | dirtySlot
  | notFound
  | leaseExpired
  | genExhausted
  deriving Repr, DecidableEq

def holdsLocalQsbrPin (w : BranchLeaseWord) : Bool :=
  match w.state with
  | BranchLeaseState.parked => true
  | _ => false

def nextLocalResume (w : BranchLeaseWord) (curEpoch maxGen : Nat) :
    BranchStatus × BranchLeaseWord :=
  match w.state with
  | BranchLeaseState.parked =>
    if w.dirty then (BranchStatus.dirtySlot, w)
    else if w.raceEpoch < curEpoch then (BranchStatus.staleEpoch, w)
    else if maxGen <= w.gen then (BranchStatus.genExhausted, w)
    else (BranchStatus.ok, { w with state := BranchLeaseState.runningLocal, dirty := false, gen := Nat.succ w.gen })
  | _ => (BranchStatus.alreadyClaimed, w)

def nextRemoteSteal (w : BranchLeaseWord) (curEpoch maxGen : Nat) :
    BranchStatus × BranchLeaseWord :=
  match w.state with
  | BranchLeaseState.parked =>
    if w.dirty then (BranchStatus.dirtySlot, w)
    else if w.raceEpoch < curEpoch then (BranchStatus.staleEpoch, w)
    else if maxGen <= w.gen then (BranchStatus.genExhausted, w)
    else (BranchStatus.ok, { w with state := BranchLeaseState.stolenRemote, gen := Nat.succ w.gen })
  | BranchLeaseState.aborted => (BranchStatus.leaseExpired, w)
  | _ => (BranchStatus.alreadyClaimed, w)

def nextAcceptResult (w : BranchLeaseWord) (claimGen claimEpoch curEpoch maxGen : Nat) :
    BranchStatus × BranchLeaseWord :=
  match w.state with
  | BranchLeaseState.aborted => (BranchStatus.leaseExpired, w)
  | BranchLeaseState.stolenRemote =>
    if w.gen != claimGen then (BranchStatus.alreadyClaimed, w)
    else if w.dirty then (BranchStatus.dirtySlot, w)
    else if w.raceEpoch != claimEpoch || w.raceEpoch < curEpoch then (BranchStatus.staleEpoch, w)
    else if maxGen <= w.gen then (BranchStatus.genExhausted, w)
    else (BranchStatus.ok, { w with state := BranchLeaseState.completed, dirty := false, gen := Nat.succ w.gen })
  | _ => (BranchStatus.alreadyClaimed, w)

theorem thm_steal_detaches_local_qsbr_pin (w : BranchLeaseWord) (ep mg : Nat)
    (h : (nextRemoteSteal w ep mg).fst = BranchStatus.ok) :
    holdsLocalQsbrPin (nextRemoteSteal w ep mg).snd = false := by
  unfold nextRemoteSteal at *
  cases hs : w.state <;> simp [hs] at h ⊢
  by_cases hd : w.dirty = true <;> simp [hd] at h ⊢
  by_cases he : w.raceEpoch < ep <;> simp [he] at h ⊢
  by_cases hg : mg <= w.gen <;> simp [hg] at h ⊢
  rfl

theorem thm_local_resume_detaches_local_qsbr_pin (w : BranchLeaseWord) (ep mg : Nat)
    (h : (nextLocalResume w ep mg).fst = BranchStatus.ok) :
    holdsLocalQsbrPin (nextLocalResume w ep mg).snd = false := by
  unfold nextLocalResume at *
  cases hs : w.state <;> simp [hs] at h ⊢
  by_cases hd : w.dirty = true <;> simp [hd] at h ⊢
  by_cases he : w.raceEpoch < ep <;> simp [he] at h ⊢
  by_cases hg : mg <= w.gen <;> simp [hg] at h ⊢
  rfl

theorem thm_no_double_steal_after_steal (w : BranchLeaseWord) (epOne epTwo mg : Nat)
    (h : (nextRemoteSteal w epOne mg).fst = BranchStatus.ok) :
    (nextRemoteSteal (nextRemoteSteal w epOne mg).snd epTwo mg).fst = BranchStatus.alreadyClaimed := by
  unfold nextRemoteSteal at *
  cases hs : w.state <;> simp [hs] at h ⊢
  by_cases hd : w.dirty = true <;> simp [hd] at h ⊢
  by_cases he : w.raceEpoch < epOne <;> simp [he] at h ⊢
  by_cases hg : mg <= w.gen <;> simp [hg] at h ⊢

theorem thm_no_local_resume_after_steal (w : BranchLeaseWord) (epOne epTwo mg : Nat)
    (h : (nextRemoteSteal w epOne mg).fst = BranchStatus.ok) :
    (nextLocalResume (nextRemoteSteal w epOne mg).snd epTwo mg).fst = BranchStatus.alreadyClaimed := by
  unfold nextRemoteSteal at *
  cases hs : w.state <;> simp [hs] at h ⊢
  by_cases hd : w.dirty = true <;> simp [hd] at h ⊢
  by_cases he : w.raceEpoch < epOne <;> simp [he] at h ⊢
  by_cases hg : mg <= w.gen <;> simp [hg] at h ⊢
  rfl

theorem thm_no_steal_after_local_resume (w : BranchLeaseWord) (epOne epTwo mg : Nat)
    (h : (nextLocalResume w epOne mg).fst = BranchStatus.ok) :
    (nextRemoteSteal (nextLocalResume w epOne mg).snd epTwo mg).fst = BranchStatus.alreadyClaimed := by
  unfold nextLocalResume at *
  cases hs : w.state <;> simp [hs] at h ⊢
  by_cases hd : w.dirty = true <;> simp [hd] at h ⊢
  by_cases he : w.raceEpoch < epOne <;> simp [he] at h ⊢
  by_cases hg : mg <= w.gen <;> simp [hg] at h ⊢
  rfl

theorem thm_dirty_branch_cannot_be_stolen (w : BranchLeaseWord) (ep mg : Nat)
    (hp : w.state = BranchLeaseState.parked) (hd : w.dirty = true) :
    (nextRemoteSteal w ep mg).fst = BranchStatus.dirtySlot := by
  simp [nextRemoteSteal, hp, hd]

theorem thm_stale_epoch_cannot_be_stolen (w : BranchLeaseWord) (ep mg : Nat)
    (hp : w.state = BranchLeaseState.parked) (hd : w.dirty = false) (hs : w.raceEpoch < ep) :
    (nextRemoteSteal w ep mg).fst = BranchStatus.staleEpoch := by
  simp [nextRemoteSteal, hp, hd, hs]

theorem thm_aborted_rejects_late_result (w : BranchLeaseWord) (cg ce ep mg : Nat)
    (ha : w.state = BranchLeaseState.aborted) :
    (nextAcceptResult w cg ce ep mg).fst = BranchStatus.leaseExpired := by
  simp [nextAcceptResult, ha]

theorem thm_accept_result_increments_gen (w : BranchLeaseWord) (cg ce ep mg : Nat)
    (h : (nextAcceptResult w cg ce ep mg).fst = BranchStatus.ok) :
    (nextAcceptResult w cg ce ep mg).snd.gen = Nat.succ w.gen := by
  unfold nextAcceptResult at *
  cases hs : w.state <;> simp [hs] at h ⊢
  by_cases hgen : w.gen = cg <;> simp [hgen] at h ⊢
  cases hd : w.dirty <;> simp [hd] at h ⊢
  by_cases he : w.raceEpoch = ce <;> simp [he] at h ⊢
  by_cases hlt : ce < ep <;> simp [hlt] at h ⊢
  by_cases hg : mg <= cg <;> simp [hg] at h ⊢

-- ============================================================================
-- Section C: Native Stdlib POSIX Signal Latch & Single-Writer Flock Exclusivity
-- ============================================================================

inductive DrainSignalKind
  | armed
  | sigterm
  | sigint
  deriving Repr, DecidableEq

structure SignalLatchState where
  stopSignal : DrainSignalKind
  count      : Nat
  deriving Repr, DecidableEq

def recordSignal (s : SignalLatchState) (incoming : DrainSignalKind) (cap : Nat) : SignalLatchState :=
  match incoming with
  | DrainSignalKind.armed => s
  | _ =>
    let nextSig := match s.stopSignal with
                   | DrainSignalKind.armed => incoming
                   | existing => existing
    let nextCnt := if s.count < cap then Nat.succ s.count else s.count
    { stopSignal := nextSig, count := nextCnt }

theorem thm_first_signal_preserved (s : SignalLatchState) (inc : DrainSignalKind) (cap : Nat)
    (hLatched : s.stopSignal = DrainSignalKind.sigterm) :
    (recordSignal s inc cap).stopSignal = DrainSignalKind.sigterm := by
  cases inc <;> simp [recordSignal, hLatched]

theorem thm_signal_count_bounded (s : SignalLatchState) (inc : DrainSignalKind) (cap : Nat)
    (hLe : s.count <= cap) :
    (recordSignal s inc cap).count <= cap := by
  cases inc <;> simp [recordSignal, hLe]
  · split
    · exact Nat.succ_le_of_lt ‹_›
    · exact hLe
  · split
    · exact Nat.succ_le_of_lt ‹_›
    · exact hLe

inductive LockAcquireResult
  | acquired
  | contended
  | ioError
  deriving Repr, DecidableEq

def tryAcquireExclusiveFlock (alreadyHeld pathValid : Bool) : LockAcquireResult :=
  if !pathValid then LockAcquireResult.ioError
  else if alreadyHeld then LockAcquireResult.contended
  else LockAcquireResult.acquired

theorem thm_exclusive_flock_single_writer (pathValid : Bool) (hv : pathValid = true) :
    tryAcquireExclusiveFlock true pathValid = LockAcquireResult.contended := by
  simp [tryAcquireExclusiveFlock, hv]

-- ============================================================================
-- Section D: Pure-Scheme Container Bounds, Epoch Ledger & PLAS Total Order
-- ============================================================================

def stHdrBoundsValid (fileSize hdrLen maxHdr : Nat) : Bool :=
  (sixteenNat <= fileSize) && (zeroNat < hdrLen) &&
  (hdrLen <= maxHdr) && (hdrLen + eightNat <= fileSize)

theorem thm_st_hdr_valid_implies_no_overrun (fileSize hdrLen maxHdr : Nat)
    (h : stHdrBoundsValid fileSize hdrLen maxHdr = true) :
    hdrLen + eightNat <= fileSize := by
  unfold stHdrBoundsValid at h
  simp [Bool.and_eq_true] at h
  exact h.right

def epochPersistAllowed (curEpoch newEpoch maxEpoch : Nat) : Bool :=
  (zeroNat < newEpoch) && (newEpoch <= maxEpoch) && (curEpoch < newEpoch)

theorem thm_epoch_persist_strictly_monotonic (cur nxt cap : Nat)
    (h : epochPersistAllowed cur nxt cap = true) :
    cur < nxt := by
  unfold epochPersistAllowed at h
  simp [Bool.and_eq_true] at h
  exact h.right

theorem thm_epoch_regression_rejected (cur nxt cap : Nat) (hLe : nxt <= cur) :
    epochPersistAllowed cur nxt cap = false := by
  unfold epochPersistAllowed
  have hNot : ¬ (cur < nxt) := Nat.not_lt.mpr hLe
  simp [hNot]

structure PlasKey where
  attained : Nat
  arrival  : Nat
  progId   : Nat
  deriving Repr, DecidableEq

def plasBetter (a b : PlasKey) (usePlas : Bool) : Bool :=
  if usePlas then
    if a.attained != b.attained then a.attained < b.attained
    else if a.arrival != b.arrival then a.arrival < b.arrival
    else a.progId < b.progId
  else
    if a.arrival != b.arrival then a.arrival < b.arrival
    else a.progId < b.progId

theorem thm_plas_better_irreflexive (a : PlasKey) (usePlas : Bool) :
    plasBetter a a usePlas = false := by
  cases usePlas <;> simp [plasBetter]

theorem thm_plas_better_asymmetric (a b : PlasKey) (usePlas : Bool)
    (h : plasBetter a b usePlas = true) :
    plasBetter b a usePlas = false := by
  cases usePlas <;> simp [plasBetter] at h ⊢
  · by_cases hArr : a.arrival = b.arrival
    · simp [hArr] at h ⊢
      exact Nat.le_of_lt h
    · have hNe : b.arrival ≠ a.arrival := fun eq => hArr eq.symm
      simp [hArr, hNe] at h ⊢
      exact Nat.le_of_lt h
  · by_cases hAtt : a.attained = b.attained
    · simp [hAtt] at h ⊢
      by_cases hArr : a.arrival = b.arrival
      · simp [hArr] at h ⊢
        exact Nat.le_of_lt h
      · have hNe : b.arrival ≠ a.arrival := fun eq => hArr eq.symm
        simp [hArr, hNe] at h ⊢
        exact Nat.le_of_lt h
    · have hNe : b.attained ≠ a.attained := fun eq => hAtt eq.symm
      simp [hAtt, hNe] at h ⊢
      exact Nat.le_of_lt h

-- ============================================================================
-- Section E: Complete Zero-Legacy Boundary Lock (Eleven Forbidden Files)
-- ============================================================================

def boundaryLockOk (deletedFiles forbiddenRegistered legacyShims : Nat) : Bool :=
  (zeroNat < deletedFiles) && (deletedFiles <= forbiddenRegistered) && (legacyShims == zeroNat)

theorem thm_zero_legacy_boundary_lock_witness :
    boundaryLockOk twelveNat twelveNat zeroNat = true := by
  decide

theorem thm_zero_legacy_rejects_any_shim (del forb shims : Nat) (hPos : zeroNat < shims) :
    boundaryLockOk del forb shims = false := by
  unfold boundaryLockOk zeroNat at *
  have hNe : shims ≠ Nat.zero := Nat.ne_of_gt hPos
  simp [hNe]

end KontinuumZeroLegacySubEightHundredFfiSafety
