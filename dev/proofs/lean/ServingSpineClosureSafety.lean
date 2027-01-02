/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: LiveServingSpineClosureSafety
  Feature:   Unified Live Post-Bandwidth Serving Spine Coherency across
             `server/scheduler-plane/post-bandwidth-live-bridge.ss`,
             `server/scheduler-plane/post-bandwidth-live-pipeline.ss`, and
             `server/http-plane/epistemic-short-circuit-adapter.ss`.

  Proves both Red-Team vulnerability counterexamples (legacy split-brain
  config fence drift, uncaptured-epoch L2-to-L0 TOCTOU promotion poisoning,
  uncoupled guarded rewind leaving stale L0 hits, HTTP short-circuit
  bypassing frontier motif refutation, and unfenced post-close mutation)
  and Blue-Team inductive safety invariants across unified config reload,
  fact mutation, coupled guarded rewind, motif refutation, coherent HTTP
  short-circuit admission, epoch-fenced L2-to-L0 promotion, and atomic close.

  Zero external imports; zero `sorry`; zero custom axioms.
-/

namespace LiveServingSpineClosureSafety

structure ServingSpineState where
  online               : Bool
  closed               : Bool
  frontierClosed       : Bool
  worldEpoch           : Nat
  policyEpoch          : Nat
  rewindEpoch          : Nat
  bridgeConfigGen      : Nat
  planeConfigGen       : Nat
  dirtyMask            : Nat
  refutedMotifs        : Nat
  slotValid            : Bool
  slotConeMask         : Nat
  slotWorldEpoch       : Nat
  slotPolicyEpoch      : Nat
  slotRewindEpoch      : Nat
  slotMotifBit         : Nat
  staleHttpHits        : Nat
  stalePromotionPoison : Nat
  postCloseMutations   : Nat
  splitBrainDrifts     : Nat
  deriving Repr, DecidableEq

def initSpine : ServingSpineState :=
  { online               := true
  , closed               := false
  , frontierClosed       := false
  , worldEpoch           := 1
  , policyEpoch          := 1
  , rewindEpoch          := 0
  , bridgeConfigGen      := 0
  , planeConfigGen       := 0
  , dirtyMask            := 0
  , refutedMotifs        := 0
  , slotValid            := false
  , slotConeMask         := 0
  , slotWorldEpoch       := 0
  , slotPolicyEpoch      := 0
  , slotRewindEpoch      := 0
  , slotMotifBit         := 0
  , staleHttpHits        := 0
  , stalePromotionPoison := 0
  , postCloseMutations   := 0
  , splitBrainDrifts     := 0 }

def masksOverlap (a b : Nat) : Bool :=
  decide ((a &&& b) != 0)

def motifIsRefuted (refutedMask motifBit : Nat) : Bool :=
  if motifBit == 0 then false else decide ((refutedMask &&& motifBit) != 0)

def spineInv (s : ServingSpineState) : Prop :=
  s.bridgeConfigGen = s.planeConfigGen ∧
  (s.closed = true → s.frontierClosed = true) ∧
  s.staleHttpHits = 0 ∧
  s.stalePromotionPoison = 0 ∧
  s.postCloseMutations = 0 ∧
  s.splitBrainDrifts = 0 ∧
  (s.slotValid = true →
    s.slotWorldEpoch ≤ s.worldEpoch ∧
    s.slotPolicyEpoch ≤ s.policyEpoch ∧
    s.slotRewindEpoch ≤ s.rewindEpoch)

-- ============================================================================
-- Section 1: Red-Team Counterexamples Against Legacy Unfenced Live Serving Spine
-- ============================================================================

def legacySplitBrainReload (s : ServingSpineState) : ServingSpineState :=
  let nextBridge := s.bridgeConfigGen + 1
  { s with
    bridgeConfigGen  := nextBridge
  , policyEpoch      := s.policyEpoch + 1
  , splitBrainDrifts := if nextBridge != s.planeConfigGen
                        then s.splitBrainDrifts + 1
                        else s.splitBrainDrifts }

theorem legacySplitBrainReload_causesPlaneConfigDrift :
    let s := legacySplitBrainReload initSpine
    s.bridgeConfigGen ≠ s.planeConfigGen ∧ s.splitBrainDrifts > 0 := by
  decide

def legacyPromoteWithoutEpochCapture (s : ServingSpineState)
    (startWorldEpoch startPolicyEpoch startRewindEpoch coneMask : Nat)
    : ServingSpineState :=
  let drifted :=
    (startWorldEpoch != s.worldEpoch) ||
    (startPolicyEpoch != s.policyEpoch) ||
    (startRewindEpoch != s.rewindEpoch)
  { s with
    slotValid            := true
  , slotConeMask         := coneMask
  , slotWorldEpoch       := s.worldEpoch
  , slotPolicyEpoch      := s.policyEpoch
  , slotRewindEpoch      := s.rewindEpoch
  , stalePromotionPoison := if drifted
                            then s.stalePromotionPoison + 1
                            else s.stalePromotionPoison }

theorem legacyPromoteWithoutEpochCapture_poisonsAfterMutation :
    let mutated : ServingSpineState := { initSpine with worldEpoch := 2 }
    let s := legacyPromoteWithoutEpochCapture mutated 1 1 0 1
    s.stalePromotionPoison > 0 := by
  decide

def legacyGuardedRewindWithoutFrontierFence (s : ServingSpineState)
    (rewindMask : Nat) : ServingSpineState :=
  let stale := s.slotValid && masksOverlap s.slotConeMask rewindMask
  { s with
    staleHttpHits := if stale then s.staleHttpHits + 1 else s.staleHttpHits }

theorem legacyGuardedRewindWithoutFrontierFence_allowsStaleHttpHit :
    let installed : ServingSpineState :=
      { initSpine with slotValid := true, slotConeMask := 1, slotWorldEpoch := 1, slotPolicyEpoch := 1 }
    let s := legacyGuardedRewindWithoutFrontierFence installed 1
    s.staleHttpHits > 0 := by
  decide

def legacyHttpShortCircuitWithoutMotifGate (s : ServingSpineState)
    (motifBit : Nat) : ServingSpineState :=
  let hitRefuted := s.slotValid && motifIsRefuted s.refutedMotifs motifBit
  { s with
    staleHttpHits := if hitRefuted then s.staleHttpHits + 1 else s.staleHttpHits }

theorem legacyHttpShortCircuitWithoutMotifGate_servesRefutedMotif :
    let refuted : ServingSpineState :=
      { initSpine with slotValid := true, slotConeMask := 1, slotWorldEpoch := 1,
                       slotPolicyEpoch := 1, refutedMotifs := 4 }
    let s := legacyHttpShortCircuitWithoutMotifGate refuted 4
    s.staleHttpHits > 0 := by
  decide

def legacyUnfencedPostCloseAdmit (s : ServingSpineState) : ServingSpineState :=
  { s with
    postCloseMutations := if s.closed then s.postCloseMutations + 1 else s.postCloseMutations }

theorem legacyUnfencedPostCloseAdmit_mutatesAfterClose :
    let closedState : ServingSpineState := { initSpine with closed := true }
    let s := legacyUnfencedPostCloseAdmit closedState
    s.postCloseMutations > 0 := by
  decide

-- ============================================================================
-- Section 2: Blue-Team Safe Transitions & Inductive Preservation Proofs
-- ============================================================================

def safeHotReloadUnifiedConfig (s : ServingSpineState) (semanticFlip : Bool)
    : ServingSpineState :=
  if s.closed then s
  else
    { s with
      bridgeConfigGen := s.bridgeConfigGen + 1
    , planeConfigGen  := s.planeConfigGen + 1
    , policyEpoch     := if semanticFlip then s.policyEpoch + 1 else s.policyEpoch }

def safeInstallSlot (s : ServingSpineState)
    (coneMask motifBit compileWorldEpoch : Nat) : ServingSpineState :=
  if s.closed || s.frontierClosed || !s.online then s
  else if masksOverlap coneMask s.dirtyMask then s
  else if motifIsRefuted s.refutedMotifs motifBit then s
  else if compileWorldEpoch != 0 && compileWorldEpoch != s.worldEpoch then s
  else
    { s with
      slotValid       := true
    , slotConeMask    := coneMask
    , slotWorldEpoch  := s.worldEpoch
    , slotPolicyEpoch := s.policyEpoch
    , slotRewindEpoch := s.rewindEpoch
    , slotMotifBit    := motifBit }

def safeFactMutation (s : ServingSpineState) (factMask : Nat)
    : ServingSpineState :=
  if s.closed then s
  else
    let evict := s.slotValid && masksOverlap s.slotConeMask factMask
    { s with
      worldEpoch   := s.worldEpoch + 1
    , dirtyMask    := s.dirtyMask ||| factMask
    , slotValid    := if evict then false else s.slotValid
    , slotConeMask := if evict then 0 else s.slotConeMask }

def safeGuardedRewind (s : ServingSpineState) (rewindMask : Nat)
    (ledgerOk : Bool) : ServingSpineState :=
  if s.closed || s.frontierClosed || !ledgerOk then s
  else
    let evict := s.slotValid && masksOverlap s.slotConeMask rewindMask
    let bumpWorld := rewindMask != 0
    { s with
      rewindEpoch  := s.rewindEpoch + 1
    , worldEpoch   := if bumpWorld then s.worldEpoch + 1 else s.worldEpoch
    , dirtyMask    := s.dirtyMask ||| rewindMask
    , slotValid    := if evict then false else s.slotValid
    , slotConeMask := if evict then 0 else s.slotConeMask }

def safeRefuteMotif (s : ServingSpineState) (motifBit : Nat)
    : ServingSpineState :=
  if s.closed || s.frontierClosed then s
  else
    { s with refutedMotifs := s.refutedMotifs ||| motifBit }

def safeHttpShortCircuitAdmissible (s : ServingSpineState)
    (reqConeMask motifBit sealWorldEpoch : Nat) (specComplete coldNovelty : Bool)
    : Bool :=
  !s.closed &&
  !s.frontierClosed &&
  s.online &&
  specComplete &&
  !coldNovelty &&
  s.slotValid &&
  !motifIsRefuted s.refutedMotifs motifBit &&
  !motifIsRefuted s.refutedMotifs s.slotMotifBit &&
  !masksOverlap reqConeMask s.dirtyMask &&
  !masksOverlap s.slotConeMask s.dirtyMask &&
  (sealWorldEpoch == 0 || s.slotWorldEpoch >= sealWorldEpoch) &&
  s.slotPolicyEpoch == s.policyEpoch &&
  s.slotRewindEpoch == s.rewindEpoch

def safeHttpShortCircuit (s : ServingSpineState)
    (reqConeMask motifBit sealWorldEpoch : Nat) (specComplete coldNovelty : Bool)
    : ServingSpineState × Bool :=
  if safeHttpShortCircuitAdmissible s reqConeMask motifBit sealWorldEpoch specComplete coldNovelty
  then (s, true)
  else (s, false)

def safeObservePromotion (s : ServingSpineState)
    (coneMask motifBit startWorldEpoch startPolicyEpoch startRewindEpoch : Nat)
    (specComplete : Bool) : ServingSpineState × Bool :=
  if s.closed || s.frontierClosed || !s.online || !specComplete then (s, false)
  else if masksOverlap coneMask s.dirtyMask then (s, false)
  else if motifIsRefuted s.refutedMotifs motifBit then (s, false)
  else if startWorldEpoch != 0 && startWorldEpoch != s.worldEpoch then (s, false)
  else if startPolicyEpoch != 0 && startPolicyEpoch != s.policyEpoch then (s, false)
  else if startRewindEpoch != 0 && startRewindEpoch != s.rewindEpoch then (s, false)
  else
    let next := safeInstallSlot s coneMask motifBit
      (if startWorldEpoch != 0 then startWorldEpoch else s.worldEpoch)
    (next, true)

def safeCloseSpine (s : ServingSpineState) : ServingSpineState :=
  { s with closed := true, frontierClosed := true }

theorem initSpine_satisfiesInv : spineInv initSpine := by
  unfold spineInv initSpine
  simp

theorem safeHotReloadUnifiedConfig_preservesInv (s : ServingSpineState)
    (semanticFlip : Bool) (h : spineInv s) :
    spineInv (safeHotReloadUnifiedConfig s semanticFlip) ∧
    (safeHotReloadUnifiedConfig s semanticFlip).bridgeConfigGen =
    (safeHotReloadUnifiedConfig s semanticFlip).planeConfigGen := by
  rcases h with ⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩
  unfold safeHotReloadUnifiedConfig
  split
  · refine ⟨⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩, hcfg⟩
  · refine ⟨⟨by dsimp only; omega, ?_, hsh, hsp, hpc, hsb, ?_⟩, by dsimp only; omega⟩
    · intro hc; exact hcl hc
    · intro hv
      have ⟨hw, hp, hr⟩ := hslot hv
      refine ⟨hw, ?_, hr⟩
      cases semanticFlip <;> simp only [↓reduceIte, Bool.false_eq_true] <;> omega

theorem safeInstallSlot_preservesInv (s : ServingSpineState)
    (coneMask motifBit compileWorldEpoch : Nat) (h : spineInv s) :
    spineInv (safeInstallSlot s coneMask motifBit compileWorldEpoch) := by
  rcases h with ⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩
  unfold safeInstallSlot
  split
  · exact ⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩
  · split
    · exact ⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩
    · split
      · exact ⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩
      · split
        · exact ⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩
        · refine ⟨hcfg, hcl, hsh, hsp, hpc, hsb, ?_⟩
          intro _
          exact ⟨Nat.le_refl _, Nat.le_refl _, Nat.le_refl _⟩

theorem safeFactMutation_preservesInv (s : ServingSpineState)
    (factMask : Nat) (h : spineInv s) :
    spineInv (safeFactMutation s factMask) := by
  rcases h with ⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩
  unfold safeFactMutation
  split
  · exact ⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩
  · refine ⟨hcfg, hcl, hsh, hsp, hpc, hsb, ?_⟩
    intro hv
    dsimp only at hv
    split at hv
    · contradiction
    · have ⟨hw, hp, hr⟩ := hslot hv
      exact ⟨by dsimp only; omega, hp, hr⟩

theorem safeGuardedRewind_couplesFrontierAndPreservesInv (s : ServingSpineState)
    (rewindMask : Nat) (ledgerOk : Bool) (h : spineInv s) :
    spineInv (safeGuardedRewind s rewindMask ledgerOk) ∧
    (s.closed = false → s.frontierClosed = false → ledgerOk = true →
      (safeGuardedRewind s rewindMask ledgerOk).rewindEpoch = s.rewindEpoch + 1) := by
  rcases h with ⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩
  unfold safeGuardedRewind
  split
  · refine ⟨⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩, ?_⟩
    intro h1 h2 h3
    simp [h1, h2, h3] at *
  · refine ⟨⟨hcfg, hcl, hsh, hsp, hpc, hsb, ?_⟩, ?_⟩
    · intro hv
      dsimp only at hv
      split at hv
      · contradiction
      · have ⟨hw, hp, hr⟩ := hslot hv
        refine ⟨?_, hp, by dsimp only; omega⟩
        dsimp only
        split <;> omega
    · intro _ _ _; rfl

theorem safeRefuteMotif_preservesInv (s : ServingSpineState) (motifBit : Nat)
    (h : spineInv s) :
    spineInv (safeRefuteMotif s motifBit) := by
  rcases h with ⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩
  unfold safeRefuteMotif
  split
  · exact ⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩
  · exact ⟨hcfg, hcl, hsh, hsp, hpc, hsb, hslot⟩

theorem safeHttpShortCircuit_rejectsClosedRefutedColdOrStale (s : ServingSpineState)
    (reqConeMask motifBit sealWorldEpoch : Nat) (specComplete coldNovelty : Bool) :
    (safeHttpShortCircuit s reqConeMask motifBit sealWorldEpoch specComplete coldNovelty).2 = true →
    s.closed = false ∧
    s.frontierClosed = false ∧
    coldNovelty = false ∧
    motifIsRefuted s.refutedMotifs motifBit = false ∧
    s.slotPolicyEpoch = s.policyEpoch ∧
    s.slotRewindEpoch = s.rewindEpoch := by
  unfold safeHttpShortCircuit safeHttpShortCircuitAdmissible
  intro hadm
  split at hadm
  · rename_i hcond
    simp only [Bool.and_eq_true, Bool.not_eq_true', beq_iff_eq] at hcond
    rcases hcond with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨h1, h2⟩, _⟩, _⟩, h5⟩, _⟩, h7⟩, _⟩, _⟩, _⟩, _⟩, h12⟩, h13⟩
    exact ⟨h1, h2, h5, h7, h12, h13⟩
  · contradiction

theorem safeObservePromotion_rejectsDriftedEpochsOrRefutedMotif (s : ServingSpineState)
    (coneMask motifBit startWorldEpoch startPolicyEpoch startRewindEpoch : Nat)
    (specComplete : Bool) (h : spineInv s) :
    spineInv (safeObservePromotion s coneMask motifBit startWorldEpoch startPolicyEpoch startRewindEpoch specComplete).1 ∧
    ((safeObservePromotion s coneMask motifBit startWorldEpoch startPolicyEpoch startRewindEpoch specComplete).2 = true →
      s.closed = false ∧
      s.frontierClosed = false ∧
      motifIsRefuted s.refutedMotifs motifBit = false ∧
      (startWorldEpoch = 0 ∨ startWorldEpoch = s.worldEpoch) ∧
      (startPolicyEpoch = 0 ∨ startPolicyEpoch = s.policyEpoch) ∧
      (startRewindEpoch = 0 ∨ startRewindEpoch = s.rewindEpoch)) := by
  unfold safeObservePromotion
  split
  · exact ⟨h, by intro hc; contradiction⟩
  · rename_i hopen
    split
    · exact ⟨h, by intro hc; contradiction⟩
    · split
      · exact ⟨h, by intro hc; contradiction⟩
      · rename_i hnotref
        split
        · exact ⟨h, by intro hc; contradiction⟩
        · rename_i hwe
          split
          · exact ⟨h, by intro hc; contradiction⟩
          · rename_i hpe
            split
            · exact ⟨h, by intro hc; contradiction⟩
            · rename_i hre
              refine ⟨safeInstallSlot_preservesInv s coneMask motifBit
                        (if startWorldEpoch != 0 then startWorldEpoch else s.worldEpoch) h, ?_⟩
              intro _
              simp only [Bool.or_eq_true, Bool.not_eq_true', not_or, Bool.not_eq_false] at hopen
              simp only [Bool.and_eq_true, bne_iff_ne, ne_eq, not_and] at hwe hpe hre
              refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩
              · cases hc : s.closed
                · rfl
                · exfalso; exact hopen.1.1.1 hc
              · cases hf : s.frontierClosed
                · rfl
                · exfalso; exact hopen.1.1.2 hf
              · cases hr : motifIsRefuted s.refutedMotifs motifBit
                · rfl
                · exfalso; exact hnotref hr
              · by_cases hw0 : startWorldEpoch = 0
                · left; exact hw0
                · right; exact Decidable.byContradiction (hwe hw0)
              · by_cases hp0 : startPolicyEpoch = 0
                · left; exact hp0
                · right; exact Decidable.byContradiction (hpe hp0)
              · by_cases hr0 : startRewindEpoch = 0
                · left; exact hr0
                · right; exact Decidable.byContradiction (hre hr0)

theorem safeCloseSpine_idempotentAndCouplesFrontier (s : ServingSpineState)
    (h : spineInv s) :
    spineInv (safeCloseSpine s) ∧
    (safeCloseSpine s).closed = true ∧
    (safeCloseSpine s).frontierClosed = true ∧
    safeCloseSpine (safeCloseSpine s) = safeCloseSpine s := by
  rcases h with ⟨hcfg, _hcl, hsh, hsp, hpc, hsb, hslot⟩
  unfold safeCloseSpine
  refine ⟨⟨hcfg, by intro _; rfl, hsh, hsp, hpc, hsb, hslot⟩, rfl, rfl, rfl⟩

inductive SpineAction where
  | hotReload   (semanticFlip : Bool)
  | installSlot (coneMask motifBit compileWorldEpoch : Nat)
  | factMutate  (factMask : Nat)
  | rewind      (rewindMask : Nat) (ledgerOk : Bool)
  | refuteMotif (motifBit : Nat)
  | httpProbe   (reqConeMask motifBit sealWorldEpoch : Nat) (specComplete coldNovelty : Bool)
  | promote     (coneMask motifBit startWorldEpoch startPolicyEpoch startRewindEpoch : Nat) (specComplete : Bool)
  | close

def applySpineAction (s : ServingSpineState) : SpineAction → ServingSpineState
  | .hotReload sf           => safeHotReloadUnifiedConfig s sf
  | .installSlot cm mb cwe  => safeInstallSlot s cm mb cwe
  | .factMutate fm          => safeFactMutation s fm
  | .rewind rm lok          => safeGuardedRewind s rm lok
  | .refuteMotif mb         => safeRefuteMotif s mb
  | .httpProbe rc mb sw sc cn => (safeHttpShortCircuit s rc mb sw sc cn).1
  | .promote cm mb sw sp sr sc => (safeObservePromotion s cm mb sw sp sr sc).1
  | .close                  => safeCloseSpine s

theorem applySpineAction_preservesInv (s : ServingSpineState) (a : SpineAction)
    (h : spineInv s) : spineInv (applySpineAction s a) := by
  cases a with
  | hotReload sf => exact (safeHotReloadUnifiedConfig_preservesInv s sf h).1
  | installSlot cm mb cwe => exact safeInstallSlot_preservesInv s cm mb cwe h
  | factMutate fm => exact safeFactMutation_preservesInv s fm h
  | rewind rm lok => exact (safeGuardedRewind_couplesFrontierAndPreservesInv s rm lok h).1
  | refuteMotif mb => exact safeRefuteMotif_preservesInv s mb h
  | httpProbe rc mb sw sc cn =>
    dsimp only [applySpineAction, safeHttpShortCircuit]
    split <;> exact h
  | promote cm mb sw sp sr sc =>
    exact (safeObservePromotion_rejectsDriftedEpochsOrRefutedMotif s cm mb sw sp sr sc h).1
  | close => exact (safeCloseSpine_idempotentAndCouplesFrontier s h).1

def runSpineTrace (s : ServingSpineState) : List SpineAction → ServingSpineState
  | []      => s
  | a :: as => runSpineTrace (applySpineAction s a) as

theorem spineTrace_preservesInv (s : ServingSpineState) (trace : List SpineAction)
    (h : spineInv s) : spineInv (runSpineTrace s trace) := by
  induction trace generalizing s with
  | nil => exact h
  | cons a rest ih =>
    exact ih (applySpineAction s a) (applySpineAction_preservesInv s a h)

end LiveServingSpineClosureSafety
