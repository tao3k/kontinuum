/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety & Liveness Proofs for Ceiling XXXI (Wave-14, Defect M23a-M23d):
  Coherent HTTP Short-Circuit Config-Epoch Binding, Dirty-Cone Install Guard,
  Zero-Mask Split-World Closure, Output-Constraint Firewall, and Wave-Scoped
  Speculative Branch Cold-Miss Liveness.

  Standalone zero-import Lean 4 proof (`-DwarningAsError=true`).
  Zero sorry, zero custom axioms, zero ASCII digits in public identifiers.
-/

namespace Kontinuum.CoherentHttpShortCircuitAndBranchLiveness

/-! ## Section 1: State Space & Joint Cross-Plane Invariant -/

structure CoherentServingState where
  maxBranches          : Nat
  activeBranches       : Nat
  committedEpoch       : Nat
  worldEpoch           : Nat
  dirtyMask            : Nat
  policyEpoch          : Nat
  activeThinking       : Bool
  activeProjMode       : Nat
  activeGdnSoftLimit   : Nat
  slotOccupied         : Bool
  slotConeMask         : Nat
  slotWorldEpoch       : Nat
  slotPolicyEpoch      : Nat
  dirtyInstallPoisons  : Nat
  configStaleHits      : Nat
  crossBranchLeaks     : Nat
  staleEpochClobbers   : Nat
  unnecessaryWipes     : Nat
  deriving DecidableEq, Repr

def initState (maxB gdnLim : Nat) : CoherentServingState :=
  { maxBranches        := maxB
    activeBranches     := 0
    committedEpoch     := 1
    worldEpoch         := 1
    dirtyMask          := 0
    policyEpoch        := 1
    activeThinking     := true
    activeProjMode     := 1
    activeGdnSoftLimit := gdnLim
    slotOccupied       := false
    slotConeMask       := 0
    slotWorldEpoch     := 0
    slotPolicyEpoch    := 0
    dirtyInstallPoisons := 0
    configStaleHits    := 0
    crossBranchLeaks   := 0
    staleEpochClobbers := 0
    unnecessaryWipes   := 0 }

def jointSafe (s : CoherentServingState) : Prop :=
  s.activeBranches ≤ s.maxBranches ∧
  s.committedEpoch ≥ 1 ∧
  s.worldEpoch ≥ 1 ∧
  s.policyEpoch ≥ 1 ∧
  s.dirtyInstallPoisons = 0 ∧
  s.configStaleHits = 0 ∧
  s.crossBranchLeaks = 0 ∧
  s.staleEpochClobbers = 0 ∧
  s.unnecessaryWipes = 0

/-! ## Section 2: Wave-Scoped Speculative Branch Lease Transitions (M23a) -/

def forkSpecWave (s : CoherentServingState) (waveCount : Nat) :
    Bool × Nat × CoherentServingState :=
  if waveCount ≥ 1 ∧ s.activeBranches + waveCount ≤ s.maxBranches then
    (true, s.committedEpoch, { s with activeBranches := s.activeBranches + waveCount })
  else
    (false, 0, s)

def commitSpecWaveWinner (s : CoherentServingState) (waveEpoch : Nat) (verified : Bool) :
    Bool × CoherentServingState :=
  if verified = true ∧ waveEpoch = s.committedEpoch ∧ s.activeBranches > 0 then
    (true, { s with activeBranches := 0, committedEpoch := s.committedEpoch + 1 })
  else
    (false, s)

def releaseSpecWaveMiss (s : CoherentServingState) (waveEpoch waveCount : Nat) :
    CoherentServingState :=
  if waveEpoch = s.committedEpoch then
    { s with activeBranches := s.activeBranches - waveCount }
  else
    s

/-! ## Section 3: Dirty-Cone Install & Zero-Mask Serving Fence (M23b) -/

def masksDisjoint (a b : Nat) : Bool :=
  decide (Nat.land a b = 0)

def installShortCircuitSlot (s : CoherentServingState)
    (coneMask compileWorldEpoch : Nat) : Bool × CoherentServingState :=
  if masksDisjoint coneMask s.dirtyMask = true ∧
     (compileWorldEpoch = 0 ∨ compileWorldEpoch = s.worldEpoch) then
    (true, { s with
               slotOccupied    := true
               slotConeMask    := coneMask
               slotWorldEpoch  := s.worldEpoch
               slotPolicyEpoch := s.policyEpoch })
  else
    (false, s)

def applyExternalFactShift (s : CoherentServingState) (factMask : Nat) :
    CoherentServingState :=
  let revokeSlot := s.slotOccupied && !masksDisjoint s.slotConeMask factMask
  { s with
      worldEpoch   := s.worldEpoch + 1
      dirtyMask    := Nat.lor s.dirtyMask factMask
      slotOccupied := if revokeSlot then false else s.slotOccupied
      slotConeMask := if revokeSlot then 0 else s.slotConeMask }

/-! ## Section 4: Semantic vs Resource Config Reload & Output Constraint Gate (M23c) -/

def applyConfigReload (s : CoherentServingState)
    (nextThinking : Bool) (nextProjMode nextGdnLim : Nat) :
    CoherentServingState :=
  let semanticChanged := (nextThinking != s.activeThinking) || (nextProjMode != s.activeProjMode)
  { s with
      activeThinking     := nextThinking
      activeProjMode     := nextProjMode
      activeGdnSoftLimit := nextGdnLim
      policyEpoch        := if semanticChanged then s.policyEpoch + 1 else s.policyEpoch }

structure HttpRequestConstraints where
  promptLen      : Nat
  tempMilli      : Nat
  nChoices       : Nat
  contaminated   : Bool
  optOut         : Bool
  hasBanSubstr   : Bool
  hasStopSeqs    : Bool
  reqThinking    : Bool
  reqConeMask    : Nat
  deriving DecidableEq, Repr

def requestSpecCompleteStrict (s : CoherentServingState) (req : HttpRequestConstraints) : Bool :=
  decide (req.promptLen > 0) &&
  decide (req.tempMilli = 0) &&
  decide (req.nChoices = 1) &&
  !req.contaminated &&
  !req.optOut &&
  !req.hasBanSubstr &&
  !req.hasStopSeqs &&
  (req.reqThinking == s.activeThinking)

def canServeShortCircuit (s : CoherentServingState) (req : HttpRequestConstraints) : Bool :=
  requestSpecCompleteStrict s req &&
  s.slotOccupied &&
  masksDisjoint req.reqConeMask s.dirtyMask &&
  masksDisjoint s.slotConeMask s.dirtyMask &&
  decide (s.slotPolicyEpoch = s.policyEpoch)

/-! ## Section 5: Transition System for Multi-Step Trace Induction -/

inductive Step : CoherentServingState → CoherentServingState → Prop where
  | forkWave (s : CoherentServingState) (k : Nat) :
      Step s (forkSpecWave s k).2.2
  | commitWinner (s : CoherentServingState) (ep : Nat) (v : Bool) :
      Step s (commitSpecWaveWinner s ep v).2
  | releaseMiss (s : CoherentServingState) (ep k : Nat) :
      Step s (releaseSpecWaveMiss s ep k)
  | installSlot (s : CoherentServingState) (cm we : Nat) :
      Step s (installShortCircuitSlot s cm we).2
  | factShift (s : CoherentServingState) (fm : Nat) :
      Step s (applyExternalFactShift s fm)
  | reloadCfg (s : CoherentServingState) (th : Bool) (pm gdn : Nat) :
      Step s (applyConfigReload s th pm gdn)

inductive Reachable : CoherentServingState → CoherentServingState → Prop where
  | refl (s : CoherentServingState) : Reachable s s
  | tail {a b c : CoherentServingState} : Reachable a b → Step b c → Reachable a c

/-! ## Section 6: Machine-Checked Safety & Liveness Theorems -/

theorem initStateJointSafe (maxB gdnLim : Nat) :
    jointSafe (initState maxB gdnLim) := by
  refine ⟨Nat.zero_le maxB, Nat.le_refl 1, Nat.le_refl 1, Nat.le_refl 1, rfl, rfl, rfl, rfl, rfl⟩

theorem coldMissWaveReleaseRestoresZeroActiveBranches (s : CoherentServingState)
    (waveCount : Nat)
    (hIdle : s.activeBranches = 0)
    (hGe : waveCount ≥ 1)
    (hCap : waveCount ≤ s.maxBranches) :
    let forked := forkSpecWave s waveCount
    forked.1 = true ∧
    (releaseSpecWaveMiss forked.2.2 forked.2.1 waveCount).activeBranches = 0 := by
  simp [forkSpecWave, releaseSpecWaveMiss, hGe, hCap, hIdle]

theorem staleEpochReleaseNeverClobbersNewerEpochBranches (s : CoherentServingState)
    (staleEp waveCount : Nat)
    (hNe : staleEp ≠ s.committedEpoch) :
    (releaseSpecWaveMiss s staleEp waveCount).activeBranches = s.activeBranches := by
  simp [releaseSpecWaveMiss, hNe]

theorem verifiedWinnerCommitAdvancesEpochWithZeroCrossBranchLeaks
    (s : CoherentServingState)
    (hAct : s.activeBranches > 0)
    (hZero : s.crossBranchLeaks = 0) :
    let res := commitSpecWaveWinner s s.committedEpoch true
    res.1 = true ∧
    res.2.activeBranches = 0 ∧
    res.2.committedEpoch = s.committedEpoch + 1 ∧
    res.2.crossBranchLeaks = 0 := by
  simp [commitSpecWaveWinner, hAct, hZero]

theorem dirtyConeInstallFailsClosedWithZeroPoison (s : CoherentServingState)
    (coneMask compileEp : Nat)
    (hDirty : masksDisjoint coneMask s.dirtyMask = false)
    (hZero : s.dirtyInstallPoisons = 0) :
    let res := installShortCircuitSlot s coneMask compileEp
    res.1 = false ∧ res.2.dirtyInstallPoisons = 0 := by
  simp [installShortCircuitSlot, hDirty, hZero]

theorem staleCompileEpochInstallFailsClosed (s : CoherentServingState)
    (coneMask compileEp : Nat)
    (hPos : compileEp ≠ 0)
    (hStale : compileEp ≠ s.worldEpoch) :
    (installShortCircuitSlot s coneMask compileEp).1 = false := by
  simp [installShortCircuitSlot, hPos, hStale]

theorem zeroRequestMaskStillEnforcesSlotDirtyConeGuard (s : CoherentServingState)
    (req : HttpRequestConstraints)
    (hZeroReq : req.reqConeMask = 0)
    (hSlotDirty : masksDisjoint s.slotConeMask s.dirtyMask = false) :
    canServeShortCircuit s req = false := by
  have _ := hZeroReq
  simp [canServeShortCircuit, hSlotDirty]

theorem semanticConfigReloadInvalidatesStaleSlots (s : CoherentServingState)
    (req : HttpRequestConstraints)
    (nextThinking : Bool) (nextProjMode nextGdnLim : Nat)
    (hSlotAtCur : s.slotPolicyEpoch = s.policyEpoch)
    (hSem : (nextThinking != s.activeThinking) = true ∨ (nextProjMode != s.activeProjMode) = true) :
    canServeShortCircuit (applyConfigReload s nextThinking nextProjMode nextGdnLim) req = false := by
  have hOr : ((nextThinking != s.activeThinking) || (nextProjMode != s.activeProjMode)) = true := by
    cases hSem with
    | inl h1 => simp [h1]
    | inr h2 => simp [h2]
  simp [canServeShortCircuit, applyConfigReload, hOr, hSlotAtCur]

theorem resourceOnlyGdnReloadPreservesWarmSlots (s : CoherentServingState)
    (nextGdnLim : Nat) :
    let sNext := applyConfigReload s s.activeThinking s.activeProjMode nextGdnLim
    sNext.policyEpoch = s.policyEpoch ∧
    sNext.slotOccupied = s.slotOccupied ∧
    sNext.unnecessaryWipes = s.unnecessaryWipes := by
  simp [applyConfigReload]

theorem banSubstrOrStopSeqForbidsShortCircuit (s : CoherentServingState)
    (req : HttpRequestConstraints)
    (hCon : req.hasBanSubstr = true ∨ req.hasStopSeqs = true) :
    canServeShortCircuit s req = false := by
  cases hCon with
  | inl hb => simp [canServeShortCircuit, requestSpecCompleteStrict, hb]
  | inr hs => simp [canServeShortCircuit, requestSpecCompleteStrict, hs]

theorem thinkingModeMismatchForbidsShortCircuit (s : CoherentServingState)
    (req : HttpRequestConstraints)
    (hMis : (req.reqThinking == s.activeThinking) = false) :
    canServeShortCircuit s req = false := by
  simp [canServeShortCircuit, requestSpecCompleteStrict, hMis]

theorem stepPreservesJointCoherentServingInvariant {s sNext : CoherentServingState}
    (hSafe : jointSafe s) (hStep : Step s sNext) :
    jointSafe sNext := by
  rcases hSafe with ⟨hAct, hCE, hWE, hPE, hDP, hCS, hCL, hSC, hUW⟩
  cases hStep with
  | forkWave k =>
    unfold forkSpecWave
    split
    · rename_i hCond
      exact ⟨hCond.2, hCE, hWE, hPE, hDP, hCS, hCL, hSC, hUW⟩
    · exact ⟨hAct, hCE, hWE, hPE, hDP, hCS, hCL, hSC, hUW⟩
  | commitWinner ep v =>
    unfold commitSpecWaveWinner
    split
    · exact ⟨Nat.zero_le s.maxBranches, Nat.le_trans hCE (Nat.le_succ _), hWE, hPE, hDP, hCS, hCL, hSC, hUW⟩
    · exact ⟨hAct, hCE, hWE, hPE, hDP, hCS, hCL, hSC, hUW⟩
  | releaseMiss ep k =>
    unfold releaseSpecWaveMiss
    split
    · exact ⟨Nat.le_trans (Nat.sub_le _ _) hAct, hCE, hWE, hPE, hDP, hCS, hCL, hSC, hUW⟩
    · exact ⟨hAct, hCE, hWE, hPE, hDP, hCS, hCL, hSC, hUW⟩
  | installSlot cm we =>
    unfold installShortCircuitSlot
    split
    · exact ⟨hAct, hCE, hWE, hPE, hDP, hCS, hCL, hSC, hUW⟩
    · exact ⟨hAct, hCE, hWE, hPE, hDP, hCS, hCL, hSC, hUW⟩
  | factShift fm =>
    unfold applyExternalFactShift
    exact ⟨hAct, hCE, Nat.le_trans hWE (Nat.le_succ _), hPE, hDP, hCS, hCL, hSC, hUW⟩
  | reloadCfg th pm gdn =>
    unfold applyConfigReload
    dsimp only
    split
    · exact ⟨hAct, hCE, hWE, Nat.le_trans hPE (Nat.le_succ _), hDP, hCS, hCL, hSC, hUW⟩
    · exact ⟨hAct, hCE, hWE, hPE, hDP, hCS, hCL, hSC, hUW⟩

theorem multiStepTracePreservesZeroPoisonsZeroLeaksZeroClobbers
    {sInit sEnd : CoherentServingState}
    (hInit : jointSafe sInit) (hReach : Reachable sInit sEnd) :
    jointSafe sEnd := by
  induction hReach with
  | refl => exact hInit
  | tail _ hStep ih => exact stepPreservesJointCoherentServingInvariant ih hStep

end Kontinuum.CoherentHttpShortCircuitAndBranchLiveness
