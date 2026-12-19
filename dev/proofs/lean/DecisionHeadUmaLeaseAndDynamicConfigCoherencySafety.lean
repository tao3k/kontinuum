-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Ceiling XXXII (Wave-15 / Defect M29a-M29c):
-- Decision-Head Metal UMA Exclusive Lease, Watermark/Epoch-Bound Prefix-Anchor
-- Safety, and Live Dynamic-Config <-> Probationary-Distiller Coherency
-- (`dev/proofs/lean/DecisionHeadUmaLeaseAndDynamicConfigCoherencySafety.lean`).
--
-- Standalone zero-import Lean 4 proof (`-DwarningAsError=true`, 0 sorry, 0 axioms,
-- zero ASCII digits in public identifiers).

namespace Kontinuum.DecisionHeadUmaLeaseAndConfigCoherency

-- ============================================================================
-- 1. Core Domain Model
-- ============================================================================

/-- Anchor validation verdict for M29c watermark + epoch + ABA prefix-cache gate. -/
inductive AnchorVerdict where
  | hitClean
  | evictDrainingWatermark
  | evictEpochDrift
  | evictAbaSlotMismatch
  deriving DecidableEq, Repr

/-- Unified cross-plane state linking:
    - M29a: live Runtime.config semantic policy epoch <-> probationary distiller
    - M29b: Actor-Fanout Decision-Head Metal UMA mount exclusive lease + generation
    - M29c: Decision-Head GDN prefix-anchor cache <-> soft-slot-limit & epochs -/
structure CoherentUmaConfigState where
  -- M29a: Dynamic Config & Probationary Distiller Coherency
  liveConfigGen             : Nat
  bridgeSyncedGen           : Nat
  activeThinking            : Bool
  activeProjMode            : Nat
  policyEpoch               : Nat
  distillerEpoch            : Nat
  distillerPendingCount     : Nat
  staleDistillerPromotions  : Nat
  -- M29b: Exclusive Metal UMA Mount Lease & Resident Generation Fence
  mountLocked               : Bool
  mountOwnerActor           : Nat
  mountLeaseGen             : Nat
  umaClobbers               : Nat
  staleResidentAborts       : Nat
  concurrentContentions     : Nat
  -- M29c: Watermark & Epoch-Bound Prefix-Anchor Cache
  physSlotCap               : Nat
  softSlotLimit             : Nat
  worldEpoch                : Nat
  anchorPresent             : Bool
  anchorSlotId              : Nat
  anchorBoundSlotEpoch      : Nat
  anchorBoundWorldEpoch     : Nat
  anchorBoundPolicyEpoch    : Nat
  poolSlotAllocated         : Bool
  poolSlotEpoch             : Nat
  staleAnchorRestores       : Nat
  drainingAnchorPins        : Nat
  abaSlotViolations         : Nat
  anchorEvictions           : Nat
  deriving DecidableEq, Repr

/-- Pure O(1) prefix-anchor admission gate (mirrors `+decision-head-uma-lease-governor`). -/
def checkPrefixAnchor
    (anchorPresent : Bool) (anchorSlotId : Nat) (softSlotLimit : Nat)
    (poolSlotAllocated : Bool) (poolSlotEpoch anchorBoundSlotEpoch : Nat)
    (worldEpoch anchorBoundWorldEpoch : Nat)
    (policyEpoch anchorBoundPolicyEpoch : Nat) : AnchorVerdict :=
  if !anchorPresent then
    .evictAbaSlotMismatch
  else if !poolSlotAllocated || poolSlotEpoch != anchorBoundSlotEpoch then
    .evictAbaSlotMismatch
  else if anchorSlotId >= softSlotLimit then
    .evictDrainingWatermark
  else if worldEpoch != anchorBoundWorldEpoch || policyEpoch != anchorBoundPolicyEpoch then
    .evictEpochDrift
  else
    .hitClean

/-- Global safety invariant across M29a, M29b, and M29c. -/
def CoherentUmaConfigState.Inv (s : CoherentUmaConfigState) : Prop :=
  s.policyEpoch ≥ 1 ∧
  s.worldEpoch ≥ 1 ∧
  s.physSlotCap ≥ 2 ∧
  s.softSlotLimit ≥ 1 ∧
  s.softSlotLimit ≤ s.physSlotCap ∧
  s.staleDistillerPromotions = 0 ∧
  s.umaClobbers = 0 ∧
  s.staleAnchorRestores = 0 ∧
  s.drainingAnchorPins = 0 ∧
  s.abaSlotViolations = 0 ∧
  (s.distillerPendingCount > 0 → s.distillerEpoch = s.policyEpoch) ∧
  (s.mountLocked = false → s.mountOwnerActor = 0) ∧
  (s.mountLocked = true → s.mountOwnerActor > 0)

def initCoherentUmaConfigState (physCap : Nat) : CoherentUmaConfigState :=
  { liveConfigGen            := 1
    bridgeSyncedGen          := 1
    activeThinking           := true
    activeProjMode           := 1
    policyEpoch              := 1
    distillerEpoch           := 1
    distillerPendingCount    := 0
    staleDistillerPromotions := 0
    mountLocked              := false
    mountOwnerActor          := 0
    mountLeaseGen            := 1
    umaClobbers              := 0
    staleResidentAborts      := 0
    concurrentContentions    := 0
    physSlotCap              := max 2 physCap
    softSlotLimit            := max 2 physCap
    worldEpoch               := 1
    anchorPresent            := false
    anchorSlotId             := 0
    anchorBoundSlotEpoch     := 0
    anchorBoundWorldEpoch    := 0
    anchorBoundPolicyEpoch   := 0
    poolSlotAllocated        := false
    poolSlotEpoch            := 0
    staleAnchorRestores      := 0
    drainingAnchorPins       := 0
    abaSlotViolations        := 0
    anchorEvictions          := 0 }

-- ============================================================================
-- 2. Transitions (M29a, M29b, M29c)
-- ============================================================================

/-- M29a: Sync a live `Runtime.config` generation into the bridge.
    Semantic change (`newThinking != activeThinking` or `newProjMode != activeProjMode`)
    advances `policyEpoch` and atomically purges `distillerPendingCount -> 0`;
    resource-only `gdnTarget` contraction updates `softSlotLimit` without bumping `policyEpoch`. -/
def stepSyncDynamicConfig
    (s : CoherentUmaConfigState)
    (newGen : Nat) (newThinking : Bool) (newProjMode : Nat) (gdnTarget : Nat) :
    CoherentUmaConfigState :=
  let semanticFlip := (newThinking != s.activeThinking) || (newProjMode != s.activeProjMode)
  let nextPolicy   := if semanticFlip then s.policyEpoch + 1 else s.policyEpoch
  let nextLimit    := min s.physSlotCap (max 1 gdnTarget)
  { s with
    liveConfigGen         := max s.liveConfigGen newGen
    bridgeSyncedGen       := max s.liveConfigGen newGen
    activeThinking        := newThinking
    activeProjMode        := newProjMode
    policyEpoch           := nextPolicy
    distillerEpoch        := if semanticFlip then nextPolicy else s.distillerEpoch
    distillerPendingCount := if semanticFlip then 0 else s.distillerPendingCount
    softSlotLimit         := nextLimit }

/-- M29a: Observe a deterministic L2 completion into the probationary distiller.
    Fails closed (no-op) if the request's explicit `reqThinking` disagrees with `activeThinking`. -/
def stepObserveProbationaryCandidate
    (s : CoherentUmaConfigState) (reqThinking : Bool) : CoherentUmaConfigState :=
  if reqThinking == s.activeThinking then
    { s with
      distillerEpoch        := s.policyEpoch
      distillerPendingCount := s.distillerPendingCount + 1 }
  else
    s

/-- M29b: Actor `actorId > 0` tries to acquire the exclusive Metal UMA mount lease. -/
def stepAcquireUmaLease
    (s : CoherentUmaConfigState) (actorId : Nat) : CoherentUmaConfigState :=
  if actorId = 0 then
    s
  else if s.mountLocked then
    { s with concurrentContentions := s.concurrentContentions + 1 }
  else
    { s with
      mountLocked     := true
      mountOwnerActor := actorId
      mountLeaseGen   := s.mountLeaseGen + 1 }

/-- M29b: Resident Metal evaluation gate. Executes ONLY when caller holds the active
    exclusive lease and matching generation; otherwise aborts fail-closed with 0 UMA clobbers. -/
def stepEvalUmaResident
    (s : CoherentUmaConfigState) (actorId leaseGen : Nat) : CoherentUmaConfigState :=
  if s.mountLocked && s.mountOwnerActor == actorId && s.mountLeaseGen == leaseGen then
    s
  else
    { s with staleResidentAborts := s.staleResidentAborts + 1 }

/-- M29b: Release the exclusive Metal UMA mount lease (only by current owner). -/
def stepReleaseUmaLease
    (s : CoherentUmaConfigState) (actorId : Nat) : CoherentUmaConfigState :=
  if s.mountLocked && s.mountOwnerActor == actorId then
    { s with
      mountLocked     := false
      mountOwnerActor := 0 }
  else
    s

/-- M29c: External world drift bumps `worldEpoch`. -/
def stepExternalWorldShift (s : CoherentUmaConfigState) : CoherentUmaConfigState :=
  { s with worldEpoch := s.worldEpoch + 1 }

/-- M29c: Pool slot recycling / reset bumps `poolSlotEpoch` (ABA hazard). -/
def stepPoolSlotRecycle (s : CoherentUmaConfigState) : CoherentUmaConfigState :=
  { s with
    poolSlotAllocated := true
    poolSlotEpoch     := s.poolSlotEpoch + 1 }

/-- M29c: Seed a fresh prefix-anchor slot strictly below `softSlotLimit`, binding
    `(slotId, poolSlotEpoch, worldEpoch, policyEpoch)`. -/
def stepSeedPrefixAnchor
    (s : CoherentUmaConfigState) (slotId : Nat) : CoherentUmaConfigState :=
  if slotId < s.softSlotLimit then
    let nextSlotEp := s.poolSlotEpoch + 1
    { s with
      anchorPresent          := true
      anchorSlotId           := slotId
      anchorBoundSlotEpoch   := nextSlotEp
      anchorBoundWorldEpoch  := s.worldEpoch
      anchorBoundPolicyEpoch := s.policyEpoch
      poolSlotAllocated      := true
      poolSlotEpoch          := nextSlotEp }
  else
    s

/-- M29c: Attempt cross-turn prefix-anchor reuse; evicts fail-closed on draining watermark,
    world/policy epoch drift, or ABA slot mismatch. -/
def stepUsePrefixAnchor (s : CoherentUmaConfigState) : CoherentUmaConfigState :=
  match checkPrefixAnchor
          s.anchorPresent s.anchorSlotId s.softSlotLimit
          s.poolSlotAllocated s.poolSlotEpoch s.anchorBoundSlotEpoch
          s.worldEpoch s.anchorBoundWorldEpoch
          s.policyEpoch s.anchorBoundPolicyEpoch with
  | .hitClean => s
  | _ =>
    { s with
      anchorPresent := false
      anchorEvictions := s.anchorEvictions + 1 }

-- ============================================================================
-- 3. Formal Theorems (12 Theorems, 0 sorry, 0 custom axioms)
-- ============================================================================

/-- Theorem: Initial state satisfies global safety invariant. -/
theorem initStateSatisfiesInv (physCap : Nat) :
    (initCoherentUmaConfigState physCap).Inv := by
  simp [CoherentUmaConfigState.Inv, initCoherentUmaConfigState]
  omega

/-- Theorem (M29a): Semantic config sync advances `policyEpoch` and purges stale distiller candidates. -/
theorem semanticConfigSyncPurgesDistiller
    (s : CoherentUmaConfigState) (newGen newProjMode gdnTarget : Nat) (newThinking : Bool)
    (hFlip : ((newThinking != s.activeThinking) || (newProjMode != s.activeProjMode)) = true) :
    (stepSyncDynamicConfig s newGen newThinking newProjMode gdnTarget).policyEpoch = s.policyEpoch + 1 ∧
    (stepSyncDynamicConfig s newGen newThinking newProjMode gdnTarget).distillerPendingCount = 0 := by
  unfold stepSyncDynamicConfig
  simp only [hFlip, ite_true]
  exact ⟨trivial, trivial⟩

/-- Theorem (M29a): Resource-only GDN slot-limit sync preserves `policyEpoch` and warm distiller state. -/
theorem resourceOnlySyncPreservesPolicyEpoch
    (s : CoherentUmaConfigState) (newGen gdnTarget : Nat) :
    (stepSyncDynamicConfig s newGen s.activeThinking s.activeProjMode gdnTarget).policyEpoch = s.policyEpoch ∧
    (stepSyncDynamicConfig s newGen s.activeThinking s.activeProjMode gdnTarget).distillerPendingCount = s.distillerPendingCount := by
  simp [stepSyncDynamicConfig]

/-- Theorem (M29a): Dynamic config sync preserves the global safety invariant. -/
theorem syncDynamicConfigPreservesInv
    (s : CoherentUmaConfigState) (newGen newProjMode gdnTarget : Nat) (newThinking : Bool)
    (h : s.Inv) :
    (stepSyncDynamicConfig s newGen newThinking newProjMode gdnTarget).Inv := by
  rcases h with ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩
  unfold CoherentUmaConfigState.Inv stepSyncDynamicConfig
  by_cases hFlip : ((newThinking != s.activeThinking) || (newProjMode != s.activeProjMode)) = true
  · simp only [hFlip, ite_true]
    refine ⟨by omega, hWorld, hCap, by omega, by omega, hStaleD, hUma, hStaleA, hDrain, hAba, by omega, hUnlk, hLk⟩
  · simp only [hFlip, Bool.false_eq_true, ite_false]
    refine ⟨hPol, hWorld, hCap, by omega, by omega, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩

/-- Theorem (M29a): Mismatched `enable_thinking` L2 candidate is rejected without polluting distiller. -/
theorem mismatchedThinkingObservationRejected
    (s : CoherentUmaConfigState) (reqThinking : Bool)
    (hNe : reqThinking ≠ s.activeThinking) :
    stepObserveProbationaryCandidate s reqThinking = s := by
  have hBeq : (reqThinking == s.activeThinking) = false := beq_false_of_ne hNe
  simp [stepObserveProbationaryCandidate, hBeq]

/-- Theorem (M29a): Observing a probationary candidate preserves the global safety invariant. -/
theorem observeProbationaryPreservesInv
    (s : CoherentUmaConfigState) (reqThinking : Bool) (h : s.Inv) :
    (stepObserveProbationaryCandidate s reqThinking).Inv := by
  rcases h with ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩
  unfold stepObserveProbationaryCandidate
  by_cases hEq : (reqThinking == s.activeThinking) = true
  · simp [hEq, CoherentUmaConfigState.Inv]
    exact ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hUnlk, hLk⟩
  · simp [hEq]
    exact ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩

/-- Theorem (M29b): Contending actor CANNOT steal an active Metal UMA mount lease. -/
theorem umaLeaseExclusionNoSteal
    (s : CoherentUmaConfigState) (otherActor : Nat)
    (hLocked : s.mountLocked = true) (hNz : otherActor ≠ 0) :
    let s' := stepAcquireUmaLease s otherActor
    s'.mountLocked = true ∧
    s'.mountOwnerActor = s.mountOwnerActor ∧
    s'.mountLeaseGen = s.mountLeaseGen ∧
    s'.umaClobbers = s.umaClobbers := by
  simp [stepAcquireUmaLease, hLocked, hNz]

/-- Theorem (M29b): Resident evaluation with stale generation or wrong owner fails closed. -/
theorem staleUmaResidentEvalFailsClosed
    (s : CoherentUmaConfigState) (actorId leaseGen : Nat)
    (hBad : ¬(s.mountLocked = true ∧ s.mountOwnerActor = actorId ∧ s.mountLeaseGen = leaseGen)) :
    (stepEvalUmaResident s actorId leaseGen).staleResidentAborts = s.staleResidentAborts + 1 ∧
    (stepEvalUmaResident s actorId leaseGen).umaClobbers = s.umaClobbers := by
  unfold stepEvalUmaResident
  have hCond : (s.mountLocked && s.mountOwnerActor == actorId && s.mountLeaseGen == leaseGen) = false := by
    cases hL : s.mountLocked
    · simp
    · by_cases hO : s.mountOwnerActor = actorId
      · by_cases hG : s.mountLeaseGen = leaseGen
        · exact absurd ⟨hL, hO, hG⟩ hBad
        · simp [hO, beq_false_of_ne hG]
      · simp [beq_false_of_ne hO]
  simp [hCond]

/-- Theorem (M29b): Acquire, resident eval, and release all preserve the global safety invariant. -/
theorem umaLeaseLifecyclePreservesInv
    (s : CoherentUmaConfigState) (actorId leaseGen : Nat) (h : s.Inv) :
    (stepAcquireUmaLease s actorId).Inv ∧
    (stepEvalUmaResident s actorId leaseGen).Inv ∧
    (stepReleaseUmaLease s actorId).Inv := by
  rcases h with ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩
  refine ⟨?_, ?_, ?_⟩
  · unfold stepAcquireUmaLease
    by_cases hZ : actorId = 0
    · simp [hZ]
      exact ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩
    · cases hL : s.mountLocked
      · simp [hZ, CoherentUmaConfigState.Inv]
        exact ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, by omega⟩
      · simp [hZ, CoherentUmaConfigState.Inv]
        exact ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hLk hL⟩
  · unfold stepEvalUmaResident
    split
    · exact ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩
    · simp [CoherentUmaConfigState.Inv]
      exact ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩
  · unfold stepReleaseUmaLease
    split
    · simp [CoherentUmaConfigState.Inv]
      exact ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist⟩
    · exact ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩

/-- Theorem (M29c): Prefix-anchor hit is admitted ONLY when slot is below soft watermark,
    allocated, and matches slot, world, and policy epochs (zero draining pins / zero ABA / zero stale restores). -/
theorem prefixAnchorHitSoundness
    (present : Bool) (slotId softLim : Nat)
    (alloc : Bool) (slotEp bSlotEp worldEp bWorldEp polEp bPolEp : Nat)
    (hHit : checkPrefixAnchor present slotId softLim alloc slotEp bSlotEp worldEp bWorldEp polEp bPolEp = .hitClean) :
    present = true ∧
    alloc = true ∧
    slotId < softLim ∧
    slotEp = bSlotEp ∧
    worldEp = bWorldEp ∧
    polEp = bPolEp := by
  unfold checkPrefixAnchor at hHit
  cases present
  · simp at hHit
  · cases alloc
    · simp at hHit
    · by_cases hS : slotEp = bSlotEp
      · by_cases hW : slotId < softLim
        · by_cases hE : worldEp = bWorldEp
          · by_cases hP : polEp = bPolEp
            · exact ⟨rfl, rfl, hW, hS, hE, hP⟩
            · have hp : (polEp != bPolEp) = true := by simp [bne_iff_ne, hP]
              simp [hS, Nat.not_le_of_lt hW, hp] at hHit
          · have he : (worldEp != bWorldEp) = true := by simp [bne_iff_ne, hE]
            simp [hS, Nat.not_le_of_lt hW, he] at hHit
        · have hge : slotId ≥ softLim := Nat.le_of_not_lt hW
          simp [hS, hge] at hHit
      · have hs : (slotEp != bSlotEp) = true := by simp [bne_iff_ne, hS]
        simp [hs] at hHit

/-- Theorem (M29c): Shrinking `softSlotLimit` below `anchorSlotId` guarantees immediate draining eviction. -/
theorem shrinkingWatermarkEvictsDrainingAnchor
    (s : CoherentUmaConfigState) (newGen gdnTarget : Nat)
    (hPresent : s.anchorPresent = true)
    (hAlloc : s.poolSlotAllocated = true)
    (hSlotEp : s.poolSlotEpoch = s.anchorBoundSlotEpoch)
    (hShrink : min s.physSlotCap (max 1 gdnTarget) ≤ s.anchorSlotId) :
    let s1 := stepSyncDynamicConfig s newGen s.activeThinking s.activeProjMode gdnTarget
    let s2 := stepUsePrefixAnchor s1
    s2.anchorPresent = false ∧ s2.anchorEvictions = s.anchorEvictions + 1 := by
  have hVerdict :
      checkPrefixAnchor
        s.anchorPresent s.anchorSlotId (min s.physSlotCap (max 1 gdnTarget))
        s.poolSlotAllocated s.poolSlotEpoch s.anchorBoundSlotEpoch
        s.worldEpoch s.anchorBoundWorldEpoch
        s.policyEpoch s.anchorBoundPolicyEpoch = .evictDrainingWatermark := by
    simp [checkPrefixAnchor, hPresent, hAlloc, hSlotEp, hShrink]
  simp [stepSyncDynamicConfig, stepUsePrefixAnchor, hVerdict]

/-- Theorem (M29c): World shift, pool slot recycle, seed, and anchor use preserve the global safety invariant. -/
theorem prefixAnchorLifecyclePreservesInv
    (s : CoherentUmaConfigState) (slotId : Nat) (h : s.Inv) :
    (stepExternalWorldShift s).Inv ∧
    (stepPoolSlotRecycle s).Inv ∧
    (stepSeedPrefixAnchor s slotId).Inv ∧
    (stepUsePrefixAnchor s).Inv := by
  rcases h with ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩
  refine ⟨?_, ?_, ?_, ?_⟩
  · exact ⟨hPol, by dsimp [stepExternalWorldShift]; omega, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩
  · exact ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩
  · unfold stepSeedPrefixAnchor
    split
    · exact ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩
    · exact ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩
  · unfold stepUsePrefixAnchor
    cases checkPrefixAnchor
            s.anchorPresent s.anchorSlotId s.softSlotLimit
            s.poolSlotAllocated s.poolSlotEpoch s.anchorBoundSlotEpoch
            s.worldEpoch s.anchorBoundWorldEpoch
            s.policyEpoch s.anchorBoundPolicyEpoch <;>
      exact ⟨hPol, hWorld, hCap, hLimLo, hLimHi, hStaleD, hUma, hStaleA, hDrain, hAba, hDist, hUnlk, hLk⟩

/-- End-to-end witness covering M29a + M29b + M29c in one deterministic trace. -/
theorem jointCoherentUmaConfigWitness :
    let sZero  := initCoherentUmaConfigState 8
    let sSeed  := stepSeedPrefixAnchor sZero 5
    let sSync  := stepSyncDynamicConfig sSeed 2 true 1 4
    let sEvict := stepUsePrefixAnchor sSync
    let sObs   := stepObserveProbationaryCandidate sEvict true
    let sFlip  := stepSyncDynamicConfig sObs 3 false 2 4
    let sAcq   := stepAcquireUmaLease sFlip 1
    let sCont  := stepAcquireUmaLease sAcq 2
    let sRel   := stepReleaseUmaLease sCont 1
    sRel.Inv ∧
    sEvict.anchorPresent = false ∧
    sEvict.anchorEvictions = 1 ∧
    sFlip.policyEpoch = 2 ∧
    sFlip.distillerPendingCount = 0 ∧
    sCont.concurrentContentions = 1 ∧
    sRel.mountLocked = false := by
  refine ⟨?_, rfl, rfl, rfl, rfl, rfl, rfl⟩
  have hZero  := initStateSatisfiesInv 8
  have hSeed  := (prefixAnchorLifecyclePreservesInv _ 5 hZero).2.2.1
  have hSync  := syncDynamicConfigPreservesInv _ 2 1 4 true hSeed
  have hEvict := (prefixAnchorLifecyclePreservesInv _ 0 hSync).2.2.2
  have hObs   := observeProbationaryPreservesInv _ true hEvict
  have hFlip  := syncDynamicConfigPreservesInv _ 3 2 4 false hObs
  have hAcq   := (umaLeaseLifecyclePreservesInv _ 1 0 hFlip).1
  have hCont  := (umaLeaseLifecyclePreservesInv _ 2 0 hAcq).1
  exact (umaLeaseLifecyclePreservesInv _ 1 0 hCont).2.2

end Kontinuum.DecisionHeadUmaLeaseAndConfigCoherency
