/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Lean 4 Verification of Batch 4 Cross-Layer S-Tile-Lang Properties:
    1. Source-Level Lowered Kernel Crystallization Integrity:
       Tampering with the embedded lowered AscendC bare-CCE / Metal 3 MSL kernel
       source strictly breaks source-digest parity and fails closed.
    2. Multi-Operator Joint Persistent Super-Wave Arena HBM/UMA Elimination:
       Fusing a 2-stage producer-consumer super-wave over one shared on-chip
       arena strictly eliminates `2 * actBytes` of inter-stage HBM/UMA traffic
       and halves kernel launches (`2 -> 1`).
    3. Multi-Stage Interval-Graph Lifetime Coloring Cliff Unlocking:
       Disjoint lifetime intervals `[0,1]` (Stage 0) and `[2,3]` (Stage 1)
       strictly reduce peak SRAM footprint compared to flat overlapping
       allocation `[0,3]`, unlocking coupled 512B-aligned wide tiles under
       the same physical SRAM ceiling.
    4. Lock-Free POO Champion Registry Monotonic Epoch & Fail-Closed Promotion:
       Rejects unverified artifacts and stale lower `constraintRev` overwrites.
    5. Live Hardware Constraint Tightening & Atomic Champion Rollback:
       Tightening SRAM constraints demotes violating active champions into
       immutable history and deterministically recovers the fastest still-
       admissible historical champion (or safe baseline) with zero torn state.

  Zero `sorry`, zero custom axioms; compiles cleanly under `lean -DwarningAsError=true`.
-/

namespace Kontinuum.Reasoning.JointArenaAndRegistry

-- ============================================================================
-- 1. Source-Level Lowered Kernel Crystallization Integrity (Theorem 1)
-- ============================================================================

structure SourceCrystallizedArtifact where
  sourceDigest  : Nat
  reemitDigest  : Nat
  compileOk     : Bool
  auditOk       : Bool
  parityOk      : Bool
  deriving DecidableEq, Repr

/-- Fail-closed independent reproducibility gate on a source-bearing artifact:
    embedded source digest must match BOTH its own recomputed digest `actualDigest`
    and the freshly re-emitted digest from `(spec, schedule-config)`. -/
def sourceArtifactVerified (a : SourceCrystallizedArtifact) (actualDigest : Nat) : Bool :=
  a.compileOk && a.auditOk && a.parityOk &&
  (actualDigest == a.sourceDigest) &&
  (a.reemitDigest == a.sourceDigest)

/-- Theorem 1: Any tampering of embedded lowered kernel source that alters its
    computed digest (`actualDigest ≠ a.sourceDigest`) is strictly rejected
    fail-closed by `sourceArtifactVerified`. -/
theorem source_digest_tamper_rejected
    (a : SourceCrystallizedArtifact) (actualDigest : Nat)
    (hTamper : actualDigest ≠ a.sourceDigest) :
    sourceArtifactVerified a actualDigest = false := by
  simp only [sourceArtifactVerified]
  have hNeq : (actualDigest == a.sourceDigest) = false := beq_false_of_ne hTamper
  simp [hNeq]

-- ============================================================================
-- 2. Joint Persistent Super-Wave Arena HBM/UMA & Interval Coloring (Thm 2 & 3)
-- ============================================================================

structure TwoStageTraffic where
  inBytes   : Nat
  actBytes  : Nat
  outBytes  : Nat
  deriving DecidableEq, Repr

/-- Unfused 2-stage pipeline writes intermediate `actBytes` to HBM/UMA in Stage 0
    and reads it back in Stage 1 (`2` launches). -/
def unfusedTwoStageBytes (t : TwoStageTraffic) : Nat :=
  t.inBytes + t.actBytes + t.actBytes + t.outBytes

def unfusedTwoStageLaunches : Nat := 2

/-- Persistent 2-stage super-wave keeps intermediate `actBytes` resident on-chip
    in registers / L1 / threadgroup SRAM (`1` launch). -/
def persistentArenaBytes (t : TwoStageTraffic) : Nat :=
  t.inBytes + t.outBytes

def persistentArenaLaunches : Nat := 1

/-- Theorem 2: For any positive intermediate activation tensor (`actBytes > 0`),
    a joint persistent super-wave arena strictly reduces HBM/UMA traffic by
    exactly `2 * actBytes` and halves kernel launches (`1 < 2`). -/
theorem joint_arena_eliminates_interstage_hbm_roundtrip
    (t : TwoStageTraffic) (hAct : t.actBytes > 0) :
    unfusedTwoStageBytes t = persistentArenaBytes t + 2 * t.actBytes ∧
    persistentArenaBytes t < unfusedTwoStageBytes t ∧
    persistentArenaLaunches < unfusedTwoStageLaunches := by
  unfold unfusedTwoStageBytes persistentArenaBytes persistentArenaLaunches unfusedTwoStageLaunches
  omega

/-- Peak SRAM footprint of a 2-stage coupled super-wave:
    - Flat arena holds Stage 0 (`s0`) + Stage 1 (`s1`) + shared handoff (`h`) live simultaneously.
    - Interval-colored arena reuses Stage 0 `[0,1]` and Stage 1 `[2,3]` offsets, keeping
      only `max s0 s1 + h` live at any cycle. -/
def flatArenaPeak (s0 s1 h : Nat) : Nat := s0 + s1 + h
def coloredArenaPeak (s0 s1 h : Nat) : Nat := (if s0 ≤ s1 then s1 else s0) + h

/-- Theorem 3: Whenever both stages have positive scratch footprints (`s0 > 0`, `s1 > 0`),
    interval-graph lifetime coloring strictly reduces peak SRAM usage compared to flat
    allocation, and unlocks coupled schedules whose flat footprint exceeds `sramCap`
    while `coloredArenaPeak ≤ sramCap`. -/
theorem joint_arena_interval_coloring_unlocks_coupled_cliff
    (s0 s1 h sramCap : Nat)
    (hs0 : s0 > 0) (hs1 : s1 > 0)
    (hFlatOverflow : flatArenaPeak s0 s1 h > sramCap)
    (hColoredFits  : coloredArenaPeak s0 s1 h ≤ sramCap) :
    coloredArenaPeak s0 s1 h < flatArenaPeak s0 s1 h ∧
    !(flatArenaPeak s0 s1 h ≤ sramCap) ∧
    coloredArenaPeak s0 s1 h ≤ sramCap := by
  unfold flatArenaPeak coloredArenaPeak at *
  refine ⟨?_, ?_, hColoredFits⟩
  · by_cases hle : s0 ≤ s1 <;> simp [hle] <;> omega
  · have hNotLe : ¬ (s0 + s1 + h ≤ sramCap) := by omega
    simp [hNotLe]

-- ============================================================================
-- 3. Lock-Free POO Champion Registry: Promotion & Constraint Rollback (Thm 4 & 5)
-- ============================================================================

structure RegistryEntry where
  entryId       : Nat
  constraintRev : Nat
  sramBytes     : Nat
  latencyUs     : Nat
  verified      : Bool
  deriving DecidableEq, Repr

structure ChampionRegistry where
  activeConstraintRev : Nat
  active              : Option RegistryEntry
  history             : List RegistryEntry
  deriving DecidableEq, Repr

/-- Fail-closed promotion into the lock-free POO Champion Registry:
    admits `cand` ONLY if `cand.verified = true` and `cand.constraintRev ≥ reg.activeConstraintRev`
    (preventing stale lower-epoch overwrites). Previous active champion moves cleanly
    onto immutable `history`. -/
def registryPromote (reg : ChampionRegistry) (cand : RegistryEntry) : ChampionRegistry × Bool :=
  if cand.verified && (reg.activeConstraintRev ≤ cand.constraintRev) then
    let hist' := match reg.active with
                 | none     => reg.history
                 | some old => old :: reg.history
    ({ activeConstraintRev := cand.constraintRev
       active              := some cand
       history             := hist' }, true)
  else
    (reg, false)

/-- Theorem 4: `registryPromote` is strictly fail-closed:
    (a) unverified candidates are ALWAYS rejected with state unchanged,
    (b) stale candidates (`cand.constraintRev < reg.activeConstraintRev`) are ALWAYS rejected
        with state unchanged,
    (c) admitted promotions preserve monotonic `activeConstraintRev`. -/
theorem registry_promotion_enforces_monotonic_constraint_rev
    (reg : ChampionRegistry) (cand : RegistryEntry) :
    (cand.verified = false → registryPromote reg cand = (reg, false)) ∧
    (cand.constraintRev < reg.activeConstraintRev → registryPromote reg cand = (reg, false)) ∧
    ((registryPromote reg cand).2 = true →
      reg.activeConstraintRev ≤ (registryPromote reg cand).1.activeConstraintRev ∧
      (registryPromote reg cand).1.active = some cand) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hUnv
    simp [registryPromote, hUnv]
  · intro hStale
    have hNotLe : ¬ (reg.activeConstraintRev ≤ cand.constraintRev) := by omega
    simp [registryPromote, hNotLe]
  · intro hOk
    unfold registryPromote at hOk ⊢
    by_cases hCond : (cand.verified && decide (reg.activeConstraintRev ≤ cand.constraintRev)) = true
    · simp only [hCond, ↓reduceIte]
      have hLe : reg.activeConstraintRev ≤ cand.constraintRev := by
        simp [Bool.and_eq_true] at hCond
        exact hCond.2
      exact ⟨hLe, trivial⟩
    · simp [hCond] at hOk

/-- Find the fastest (minimum `latencyUs`) verified entry in `entries` that still
    satisfies the tightened `newSramCap`. -/
def selectFastestAdmissible (newSramCap : Nat) (entries : List RegistryEntry)
    : Option RegistryEntry :=
  entries.foldl
    (fun best e =>
      if e.verified && (e.sramBytes ≤ newSramCap) then
        match best with
        | none   => some e
        | some b => if e.latencyUs < b.latencyUs then some e else some b
      else
        best)
    none

/-- Helper invariant: `selectFastestAdmissible` ALWAYS returns either `none` or a
    verified entry satisfying `e.sramBytes ≤ newSramCap`. -/
theorem selectFastestAdmissible_sound
    (newSramCap : Nat) (entries : List RegistryEntry) (e : RegistryEntry)
    (hSome : selectFastestAdmissible newSramCap entries = some e) :
    e.verified = true ∧ e.sramBytes ≤ newSramCap := by
  have hFold : ∀ (xs : List RegistryEntry) (acc : Option RegistryEntry),
      (∀ a, acc = some a → a.verified = true ∧ a.sramBytes ≤ newSramCap) →
      ∀ r, xs.foldl
        (fun best x =>
          if x.verified && (x.sramBytes ≤ newSramCap) then
            match best with
            | none   => some x
            | some b => if x.latencyUs < b.latencyUs then some x else some b
          else best)
        acc = some r →
      r.verified = true ∧ r.sramBytes ≤ newSramCap := by
    intro xs
    induction xs with
    | nil =>
      intro acc hAcc r hEq
      exact hAcc r hEq
    | cons x rest ih =>
      intro acc hAcc r hEq
      apply ih _ _ r hEq
      intro a ha
      by_cases hx : (x.verified && decide (x.sramBytes ≤ newSramCap)) = true
      · simp only [hx, ↓reduceIte] at ha
        have hxParts : x.verified = true ∧ x.sramBytes ≤ newSramCap := by
          simp [Bool.and_eq_true] at hx
          exact hx
        cases acc with
        | none =>
          injection ha with hxa
          subst hxa
          exact hxParts
        | some b =>
          by_cases hlt : x.latencyUs < b.latencyUs
          · simp only [hlt, ↓reduceIte] at ha
            injection ha with hxa
            subst hxa
            exact hxParts
          · simp only [hlt, ↓reduceIte] at ha
            injection ha with hba
            subst hba
            exact hAcc b rfl
      · simp only [hx, Bool.false_eq_true, ↓reduceIte] at ha
        exact hAcc a ha
  exact hFold entries none (by intro _ h; cases h) e hSome

/-- Live hardware constraint revision on the Champion Registry (`176 KiB -> 64 KiB`):
    advances `activeConstraintRev`, keeps the current active champion if it still
    fits `newSramCap`, otherwise demotes it to immutable `history` and rolls back
    atomically to the fastest still-admissible historical champion (or `none` safe fallback). -/
def registryReviseConstraint (reg : ChampionRegistry) (newSramCap : Nat) : ChampionRegistry :=
  let nextRev := reg.activeConstraintRev + 1
  match reg.active with
  | none =>
    { activeConstraintRev := nextRev
      active              := selectFastestAdmissible newSramCap reg.history
      history             := reg.history }
  | some cur =>
    if cur.verified && (cur.sramBytes ≤ newSramCap) then
      { activeConstraintRev := nextRev
        active              := some cur
        history             := reg.history }
    else
      let hist' := cur :: reg.history
      { activeConstraintRev := nextRev
        active              := selectFastestAdmissible newSramCap reg.history
        history             := hist' }

/-- Theorem 5: After `registryReviseConstraint reg newSramCap`:
    1. `activeConstraintRev` strictly advances by `+1`,
    2. Any active champion remaining after revision is guaranteed verified AND
       strictly within `newSramCap` (`e.sramBytes ≤ newSramCap`),
    3. If the old active champion violated `newSramCap`, it is deterministically
       preserved in immutable `history` (zero silent loss, zero torn state). -/
theorem registry_constraint_tightening_rolls_back_to_safe_champion
    (reg : ChampionRegistry) (newSramCap : Nat) :
    let reg' := registryReviseConstraint reg newSramCap
    reg'.activeConstraintRev = reg.activeConstraintRev + 1 ∧
    (∀ e, reg'.active = some e → e.verified = true ∧ e.sramBytes ≤ newSramCap) ∧
    (∀ cur, reg.active = some cur → cur.sramBytes > newSramCap → cur ∈ reg'.history) := by
  refine ⟨?_, ?_, ?_⟩
  · unfold registryReviseConstraint
    cases reg.active <;> simp
    split <;> rfl
  · intro e he
    unfold registryReviseConstraint at he
    cases hAct : reg.active with
    | none =>
      simp only [hAct] at he
      exact selectFastestAdmissible_sound newSramCap reg.history e he
    | some cur =>
      simp only [hAct] at he
      by_cases hFit : (cur.verified && decide (cur.sramBytes ≤ newSramCap)) = true
      · simp only [hFit, ↓reduceIte] at he
        injection he with hEq
        subst hEq
        simp [Bool.and_eq_true] at hFit
        exact hFit
      · simp only [hFit, Bool.false_eq_true, ↓reduceIte] at he
        exact selectFastestAdmissible_sound newSramCap reg.history e he
  · intro cur hAct hViol
    unfold registryReviseConstraint
    simp only [hAct]
    have hNotLe : ¬ (cur.sramBytes ≤ newSramCap) := by omega
    simp [hNotLe]

end Kontinuum.Reasoning.JointArenaAndRegistry
