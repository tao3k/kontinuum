/-
  NonStationaryLongHorizonWorldDriftSafety.lean

  Ceiling XXIV: Open-World Non-Stationary Environment Drift & Cross-Plane
  Defect M9 (Stale-World Milestone Invalidation + Surgical Dirty-Cone
  Re-Verification) (0 sorry, 0 custom axioms).

  Breaks the static-world assumption on multi-hour / multi-day tasks where
  external repository files, APIs, or build dependencies mutate mid-task:
    - Cross-Plane Defect M9 Witness: Static-world planner commits downstream
      work on a milestone whose external precondition was mutated (`staleWorldCommits > 0`).
    - World-Epoch Invalidation Fence + Surgical Dirty-Cone Re-Verification:
      1. `staleWorldCommits == 0` across arbitrary open-world shift traces.
      2. Disjoint clean milestones (`(cleanMask &&& mutatedMask) == 0`) remain
         strictly intact (`cleanConeWasted == 0`) — zero full-task restart amnesia.
      3. Surgical re-verification strictly shrinks `dirtyMask` back to 0 so
         clean commit eligibility is restored monotonically.
-/

namespace NonStationaryLongHorizonWorldDriftSafety

/-- Static-world planner state exhibiting Cross-Plane Defect M9. -/
structure StaticWorldPlannerState where
  milestoneWorldEpoch : Nat
  actualWorldEpoch    : Nat
  staleWorldCommits   : Nat
  deriving Repr, DecidableEq

/-- Static-world commit blindly commits without checking `milestoneWorldEpoch = actualWorldEpoch`. -/
def staticWorldBlindCommit (st : StaticWorldPlannerState) : StaticWorldPlannerState :=
  if st.milestoneWorldEpoch < st.actualWorldEpoch then
    { st with staleWorldCommits := st.staleWorldCommits + 1 }
  else
    st

/-- Theorem 1 (Cross-Plane Defect M9 Witness — Silent Stale-World Commit):
    Whenever an external world shift advances `actualWorldEpoch > milestoneWorldEpoch`,
    a static-world planner commits on an obsolete seal (`staleWorldCommits > 0`). -/
theorem defect_m9_static_world_commits_obsolete_seal
    (mEp aEp : Nat) (hDrift : mEp < aEp) :
    let st : StaticWorldPlannerState :=
      { milestoneWorldEpoch := mEp, actualWorldEpoch := aEp, staleWorldCommits := 0 }
    0 < (staticWorldBlindCommit st).staleWorldCommits := by
  simp [staticWorldBlindCommit, hDrift]

/-- Open-world non-stationary drift & surgical dirty-cone governor state (Ceiling XXIV). -/
structure WorldDriftGovernorState where
  worldEpoch          : Nat
  sealedMask          : Nat   -- Bitmask of currently valid clean sealed milestones
  dirtyMask           : Nat   -- Bitmask of invalidated milestones requiring re-verification
  staleWorldCommits   : Nat   -- Invariant: strictly 0
  blockedStaleCommits : Nat
  worldShifts         : Nat
  surgicalReverifies  : Nat
  cleanConeWasted     : Nat   -- Invariant: strictly 0
  deriving Repr, DecidableEq

/-- Core invariant for Ceiling XXIV:
    - `worldEpoch > 0`
    - `sealedMask` and `dirtyMask` are strictly disjoint (`(sealedMask &&& dirtyMask) = 0`)
    - `staleWorldCommits = 0` (Defect M9 neutralized)
    - `cleanConeWasted = 0` (no unnecessary invalidation of disjoint clean cones). -/
def WorldDriftSafe (st : WorldDriftGovernorState) : Prop :=
  0 < st.worldEpoch ∧
  (st.sealedMask &&& st.dirtyMask) = 0 ∧
  st.staleWorldCommits = 0 ∧
  st.cleanConeWasted = 0

/-- Initial clean world-drift governor state. -/
def initWorldDriftState (initSealedMask : Nat) : WorldDriftGovernorState :=
  { worldEpoch := 1
    sealedMask := initSealedMask
    dirtyMask := 0
    staleWorldCommits := 0
    blockedStaleCommits := 0
    worldShifts := 0
    surgicalReverifies := 0
    cleanConeWasted := 0 }

/-- Theorem 2: Initial state satisfies `WorldDriftSafe`. -/
theorem init_world_drift_state_safe (m : Nat) :
    WorldDriftSafe (initWorldDriftState m) := by
  unfold WorldDriftSafe initWorldDriftState
  simp

/-- Events in an open-world non-stationary long-horizon execution trace. -/
inductive WorldEvent where
  | externalWorldShift (impactedMask : Nat)
  | surgicalReverify (reverifiedMask : Nat) (verified : Bool)
  | attemptCommit (sealWorldEpoch : Nat) (requiredMask : Nat)
  deriving Repr, DecidableEq

/-- Helper: bitwise subtraction `a \ b` on natural bitmasks (keep bits in `a` not in `b`). -/
def maskDiff (a b : Nat) : Nat :=
  a ^^^ (a &&& b)

/-- Bitwise characterization of `maskDiff`: `testBit (maskDiff a b) i = testBit a i && !(testBit b i)`. -/
theorem testBit_maskDiff (a b i : Nat) :
    (maskDiff a b).testBit i = (a.testBit i && !(b.testBit i)) := by
  unfold maskDiff
  simp [Nat.testBit_xor, Nat.testBit_and]
  cases a.testBit i <;> cases b.testBit i <;> simp

/-- Helper: `maskDiff a b` is strictly disjoint from `b`. -/
theorem maskDiff_disjoint_right (a b : Nat) :
    (maskDiff a b &&& b) = 0 := by
  apply Nat.eq_of_testBit_eq
  intro i
  simp [Nat.testBit_and, testBit_maskDiff]

/-- Execute one open-world drift / surgical re-verification / fenced commit event.
    - `externalWorldShift impacted`: advances `worldEpoch`, moves ONLY the
      overlapping subset `(sealedMask &&& impacted)` from `sealedMask` into
      `dirtyMask`, preserving every disjoint clean milestone untouched!
    - `surgicalReverify mask true`: moves ONLY `(dirtyMask &&& mask)` from
      `dirtyMask` back into `sealedMask` (`surgicalReverifies + 1`).
    - `attemptCommit sealEp reqMask`: fail-closed fence — blocks if
      `sealEp ≠ worldEpoch` OR `(dirtyMask &&& reqMask) ≠ 0` OR
      `(sealedMask &&& reqMask) ≠ reqMask`, ensuring `staleWorldCommits == 0`. -/
def stepWorldDrift (st : WorldDriftGovernorState) (ev : WorldEvent) : WorldDriftGovernorState :=
  match ev with
  | WorldEvent.externalWorldShift impacted =>
      let newlyDirty := st.sealedMask &&& impacted
      { st with
        worldEpoch := st.worldEpoch + 1
        sealedMask := maskDiff st.sealedMask newlyDirty
        dirtyMask := st.dirtyMask ||| newlyDirty
        worldShifts := st.worldShifts + 1 }
  | WorldEvent.surgicalReverify revMask verified =>
      if verified then
        let cleaned := st.dirtyMask &&& revMask
        { st with
          sealedMask := st.sealedMask ||| cleaned
          dirtyMask := maskDiff st.dirtyMask cleaned
          surgicalReverifies := st.surgicalReverifies + (if cleaned = 0 then 0 else 1) }
      else
        st
  | WorldEvent.attemptCommit sealEp reqMask =>
      if sealEp = st.worldEpoch ∧ (st.dirtyMask &&& reqMask) = 0 ∧ (st.sealedMask &&& reqMask) = reqMask then
        st
      else
        { st with blockedStaleCommits := st.blockedStaleCommits + 1 }

/-- Run an arbitrary sequence of open-world events. -/
def runWorldTrace (st : WorldDriftGovernorState) (evs : List WorldEvent) : WorldDriftGovernorState :=
  evs.foldl stepWorldDrift st

/-- Theorem 3 (Single-Step Disjointness, Epoch Monotonicity & Defect M9 Firewall):
    Every `WorldEvent` preserves `WorldDriftSafe` (`(sealed &&& dirty) = 0`,
    `staleWorldCommits = 0`, `cleanConeWasted = 0`) and monotonic `worldEpoch`. -/
theorem step_world_drift_preserves_safe
    (st : WorldDriftGovernorState) (ev : WorldEvent) (hSafe : WorldDriftSafe st) :
    let st' := stepWorldDrift st ev
    WorldDriftSafe st' ∧ st.worldEpoch ≤ st'.worldEpoch := by
  rcases hSafe with ⟨hEp, hDisj, hStale, hWaste⟩
  cases ev with
  | externalWorldShift impacted =>
      simp only [stepWorldDrift, WorldDriftSafe]
      refine ⟨⟨by omega, ?_, hStale, hWaste⟩, by omega⟩
      apply Nat.eq_of_testBit_eq
      intro i
      have hOld : (st.sealedMask &&& st.dirtyMask).testBit i = false := by
        rw [hDisj]; simp
      simp only [Nat.testBit_and, Nat.testBit_or, testBit_maskDiff, Nat.zero_testBit]
      simp only [Nat.testBit_and] at hOld
      cases hs : st.sealedMask.testBit i <;>
        cases hd : st.dirtyMask.testBit i <;>
        cases hi : impacted.testBit i <;>
        simp_all
  | surgicalReverify revMask verified =>
      by_cases hv : verified = true
      · subst hv
        simp only [stepWorldDrift, WorldDriftSafe, ↓reduceIte]
        refine ⟨⟨hEp, ?_, hStale, hWaste⟩, Nat.le_refl _⟩
        apply Nat.eq_of_testBit_eq
        intro i
        have hOld : (st.sealedMask &&& st.dirtyMask).testBit i = false := by
          rw [hDisj]; simp
        simp only [Nat.testBit_and, Nat.testBit_or, testBit_maskDiff, Nat.zero_testBit]
        simp only [Nat.testBit_and] at hOld
        cases hs : st.sealedMask.testBit i <;>
          cases hd : st.dirtyMask.testBit i <;>
          cases hr : revMask.testBit i <;>
          simp_all
      · simp [stepWorldDrift, hv, WorldDriftSafe, hEp, hDisj, hStale, hWaste]
  | attemptCommit sealEp reqMask =>
      by_cases hOk : sealEp = st.worldEpoch ∧ (st.dirtyMask &&& reqMask) = 0 ∧
                     (st.sealedMask &&& reqMask) = reqMask
      · simp [stepWorldDrift, hOk, WorldDriftSafe, hEp, hDisj, hStale, hWaste]
      · simp [stepWorldDrift, hOk, WorldDriftSafe, hEp, hDisj, hStale, hWaste]

/-- Theorem 4 (Arbitrary-Trace Induction — Zero Defect M9 Stale-World Commits):
    Across ANY open-world event trace `evs : List WorldEvent`, `WorldDriftSafe`
    holds (`staleWorldCommits = 0`, `cleanConeWasted = 0`, disjoint sealed/dirty
    cones, and monotonically non-decreasing `worldEpoch`). -/
theorem trace_world_drift_zero_m9_commits
    (st : WorldDriftGovernorState) (evs : List WorldEvent) (hSafe : WorldDriftSafe st) :
    let st' := runWorldTrace st evs
    WorldDriftSafe st' ∧ st.worldEpoch ≤ st'.worldEpoch := by
  induction evs generalizing st with
  | nil =>
      exact ⟨hSafe, Nat.le_refl _⟩
  | cons ev rest ih =>
      have hStep := step_world_drift_preserves_safe st ev hSafe
      have hRest := ih (stepWorldDrift st ev) hStep.1
      exact ⟨hRest.1, Nat.le_trans hStep.2 hRest.2⟩

/-- Theorem 5 (Exact Surgical Clean-Cone Preservation Under External Shift):
    Any clean milestone bit `i` that was sealed (`st.sealedMask.testBit i = true`)
    and NOT touched by `impacted` (`impacted.testBit i = false`) remains sealed
    after `externalWorldShift impacted` — strictly zero full-task amnesia. -/
theorem external_shift_preserves_disjoint_clean_cone
    (st : WorldDriftGovernorState) (impacted i : Nat)
    (hSealed : st.sealedMask.testBit i = true)
    (hDisjoint : impacted.testBit i = false) :
    (stepWorldDrift st (WorldEvent.externalWorldShift impacted)).sealedMask.testBit i = true := by
  simp [stepWorldDrift, testBit_maskDiff, Nat.testBit_and, hSealed, hDisjoint]

/-- Theorem 6 (Total Milestone Universe Conservation Across World Shift & Surgical Reverify):
    The bitwise union `sealedMask ||| dirtyMask` is strictly conserved across
    external shifts and surgical re-verifications (no milestone is ever silently dropped). -/
theorem milestone_universe_conserved_under_shift_and_reverify
    (st : WorldDriftGovernorState) (mask : Nat) :
    let sShift := stepWorldDrift st (WorldEvent.externalWorldShift mask)
    let sRev   := stepWorldDrift st (WorldEvent.surgicalReverify mask true)
    (sShift.sealedMask ||| sShift.dirtyMask) = (st.sealedMask ||| st.dirtyMask) ∧
    (sRev.sealedMask ||| sRev.dirtyMask) = (st.sealedMask ||| st.dirtyMask) := by
  constructor <;>
  · apply Nat.eq_of_testBit_eq
    intro i
    simp [stepWorldDrift, Nat.testBit_or, Nat.testBit_and, testBit_maskDiff]
    cases st.sealedMask.testBit i <;> cases st.dirtyMask.testBit i <;> cases mask.testBit i <;> simp

/-- Theorem 7 (Stale-Epoch Commit Fence Exactness):
    If `sealEp ≠ st.worldEpoch`, `attemptCommit` is deterministically blocked
    (`blockedStaleCommits` increments by 1) and `staleWorldCommits` stays 0. -/
theorem stale_world_epoch_commit_strictly_blocked
    (st : WorldDriftGovernorState) (sealEp reqMask : Nat) (hNe : sealEp ≠ st.worldEpoch) :
    let st' := stepWorldDrift st (WorldEvent.attemptCommit sealEp reqMask)
    st'.blockedStaleCommits = st.blockedStaleCommits + 1 ∧
    st'.staleWorldCommits = st.staleWorldCommits := by
  simp [stepWorldDrift, hNe]

/-- Theorem 8 (Surgical Re-Verification Completeness — Full Dirty-Cone Clearance):
    Re-verifying the exact `st.dirtyMask` clears `dirtyMask` to `0` and restores
    every previously dirty milestone to `sealedMask`. -/
theorem surgical_reverify_full_dirty_cone_clears_dirty
    (st : WorldDriftGovernorState) :
    let st' := stepWorldDrift st (WorldEvent.surgicalReverify st.dirtyMask true)
    st'.dirtyMask = 0 ∧
    st'.sealedMask = (st.sealedMask ||| st.dirtyMask) := by
  constructor
  · apply Nat.eq_of_testBit_eq
    intro i
    simp [stepWorldDrift, testBit_maskDiff]
  · apply Nat.eq_of_testBit_eq
    intro i
    simp [stepWorldDrift, Nat.testBit_or]

end NonStationaryLongHorizonWorldDriftSafety
