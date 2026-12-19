/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: FrontierGovernanceCrossPillarSafety
  Target Scheme Namespace: :tao3k/kontinuum/server/epistemic-plane/frontier-governance
                           :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-pipeline
  Feature: Unified Post-Bandwidth Cross-Pillar Epistemic Frontier Governance Coordinator
           wiring Still-Slab / Still-Bitset Graph-Diff Morphism, Reversible Causal-Cone
           Continuation, Counterfactual Causal Refutation, Proof-Carrying Skill Cartridges,
           Super-Byzantine CRDT Mesh, Self-Evolving Verifier & Sovereign Godelian Boundary,
           Proof-Carrying Epistemic-to-Silicon Joint Synthesis, Bijective Semantic Residual
           Transport, Margin-Certified Depth-Adaptive Early-Exit, and Atomic Shutdown Fence.

  Zero-import standalone Lean 4 proof (zero sorry, zero custom axioms).
-/

namespace FrontierGovernanceCrossPillarSafety

def maxWaveOps : Nat := 16
def maxWaveRetries : Nat := 2
def maxVsyncSliceUs : Nat := 1500
def maxSlcMib : Nat := 24
def maxAntiDosVerifyUs : Nat := 500
def maxPerturbBound : Nat := 1000000000

/-- Unified cross-pillar frontier governance coordinator state. -/
structure CoordinatorState where
  graphEpoch : Nat
  rewindEpoch : Nat
  godelianEpoch : Nat
  foreignRevEpoch : Nat
  hostCapCeiling : Nat
  rootTcbMask : Nat
  fastOracleMask : Nat
  forbiddenMask : Nat
  crdtMask : Nat
  siliconFenceOpen : Bool
  certGraphEpoch : Nat
  certRewindEpoch : Nat
  certGodelianEpoch : Nat
  closed : Bool
  staleSiliconBlocked : Nat
  staleResidualBlocked : Nat
  censorshipBlocked : Nat
  rewardHacksBlocked : Nat
  antidosDropped : Nat
  deriving DecidableEq, Repr

/-- Bitwise subset relation: every bit set in `sub` is also set in `sup`. -/
def maskSubset (sub sup : Nat) : Prop :=
  (sub &&& sup) = sub

/-- Exact soundness & coherence invariant across all unified frontier pillars. -/
def CoordinatorInv (s : CoordinatorState) : Prop :=
  s.graphEpoch >= 1 ∧
  s.rewindEpoch >= 1 ∧
  s.godelianEpoch >= 1 ∧
  s.foreignRevEpoch >= 1 ∧
  maskSubset s.fastOracleMask s.rootTcbMask ∧
  (s.closed = true → s.siliconFenceOpen = false) ∧
  (s.siliconFenceOpen = true →
    s.certGraphEpoch = s.graphEpoch ∧
    s.certRewindEpoch = s.rewindEpoch ∧
    s.certGodelianEpoch = s.godelianEpoch)

def initCoordinator (hostCap rootMask : Nat) : CoordinatorState :=
  { graphEpoch := 1
    rewindEpoch := 1
    godelianEpoch := 1
    foreignRevEpoch := 1
    hostCapCeiling := hostCap
    rootTcbMask := rootMask
    fastOracleMask := 1 &&& rootMask
    forbiddenMask := 0
    crdtMask := 0
    siliconFenceOpen := false
    certGraphEpoch := 0
    certRewindEpoch := 0
    certGodelianEpoch := 0
    closed := false
    staleSiliconBlocked := 0
    staleResidualBlocked := 0
    censorshipBlocked := 0
    rewardHacksBlocked := 0
    antidosDropped := 0 }

theorem maskSubset_zero (sup : Nat) : maskSubset 0 sup := by
  unfold maskSubset
  simp

theorem maskSubset_land_self (a b : Nat) : maskSubset (a &&& b) b := by
  unfold maskSubset
  apply Nat.eq_of_testBit_eq
  intro i
  simp [Nat.testBit_and]

theorem maskSubset_lor {a b sup : Nat} (ha : maskSubset a sup) (hb : maskSubset b sup) :
    maskSubset (a ||| b) sup := by
  unfold maskSubset at *
  apply Nat.eq_of_testBit_eq
  intro i
  have hta : (a &&& sup).testBit i = a.testBit i := congrArg (fun x => x.testBit i) ha
  have htb : (b &&& sup).testBit i = b.testBit i := congrArg (fun x => x.testBit i) hb
  simp only [Nat.testBit_and, Nat.testBit_or] at hta htb ⊢
  cases hsup : sup.testBit i <;> simp [hsup] at hta htb ⊢ <;> simp [hta, htb]

theorem initCoordinator_satisfiesInv (hostCap rootMask : Nat) :
    CoordinatorInv (initCoordinator hostCap rootMask) := by
  unfold CoordinatorInv initCoordinator
  dsimp only
  refine ⟨by omega, by omega, by omega, by omega, maskSubset_land_self 1 rootMask, ?_, ?_⟩
  · intro h; cases h
  · intro h; cases h

/-! ==========================================================================
    PART A: RED-TEAM COUNTEREXAMPLES (LEGACY / NAIVE CROSS-PILLAR DEFECTS)
    ========================================================================== -/

/-- Legacy rewind did not bump `rewindEpoch` or close the silicon effect fence. -/
def legacyRewindCone (s : CoordinatorState) : CoordinatorState :=
  s

/-- Legacy silicon dispatch skipped checking `rewindEpoch` / `siliconFenceOpen`. -/
def legacySiliconDispatchAllowed (certGraphEp liveGraphEp : Nat) : Bool :=
  certGraphEp == liveGraphEp

/-- Red-Team Counterexample: after a causal-cone rewind, legacy silicon dispatch
    still executes a pre-rewind certificate because `rewindEpoch` was never bumped
    nor checked against `certRewindEpoch`. -/
theorem legacyRewindAllowsStaleSiliconDispatch :
    ∃ (s : CoordinatorState),
      CoordinatorInv s ∧
      s.siliconFenceOpen = true ∧
      legacySiliconDispatchAllowed s.certGraphEpoch (legacyRewindCone s).graphEpoch = true := by
  refine ⟨{ initCoordinator 7 15 with
              siliconFenceOpen := true
              certGraphEpoch := 1
              certRewindEpoch := 1
              certGodelianEpoch := 1 }, ?_, rfl, rfl⟩
  unfold CoordinatorInv initCoordinator
  dsimp only
  refine ⟨by omega, by omega, by omega, by omega, maskSubset_land_self 1 15, ?_, ?_⟩
  · intro h; cases h
  · intro _; exact ⟨rfl, rfl, rfl⟩

/-- Legacy depth-adaptive early-exit omitted `sliceUs >= 0` (modeled on Int). -/
def legacyDepthExitSafe (zOne zTwo remPerturb sliceUs : Int) (recurrentSynced : Bool) : Bool :=
  recurrentSynced && decide (remPerturb >= 0) && decide (sliceUs <= maxVsyncSliceUs) &&
    decide (zOne - zTwo > 2 * remPerturb)

/-- Red-Team Counterexample: negative `sliceUs` bypasses the legacy depth-exit gate. -/
theorem legacyNegativeSliceDepthExitBypass :
    legacyDepthExitSafe 2000 200 800 (-5) true = true := by
  native_decide

/-- Legacy residual admission checked bijection only, ignoring `rewindEpoch` staleness. -/
def legacyResidualAdmitAllowed (symPred rawVal sentRes : Int) : Bool :=
  decide (symPred + sentRes = rawVal)

/-- Red-Team Counterexample: legacy residual admission accepts a stale pre-rewind frame
    (`reqRewindEp < liveRewindEp`) whenever the scalar sum matches. -/
theorem legacyRewindAllowsStaleResidualAdmission :
    ∃ (reqRewindEp liveRewindEp : Nat),
      reqRewindEp < liveRewindEp ∧
      legacyResidualAdmitAllowed 10 13 3 = true := by
  exact ⟨1, 2, by omega, rfl⟩

/-- Legacy unauthenticated Godelian advance without human signature check. -/
def legacyGodelianAdvance (ep : Nat) : Nat := ep + 1

/-- Red-Team Counterexample: unauthenticated caller advances sovereign root epoch. -/
theorem legacyUnauthenticatedGodelianBypass :
    ∃ (ep : Nat), legacyGodelianAdvance ep > ep := by
  exact ⟨1, by unfold legacyGodelianAdvance; omega⟩

/-- Legacy coordinator had no `closed` fence, so post-teardown mutations still mutated epochs. -/
def legacyCommitWaveWithoutCloseFence (s : CoordinatorState) : CoordinatorState :=
  { s with graphEpoch := s.graphEpoch + 1 }

/-- Red-Team Counterexample: legacy commit advances `graphEpoch` even when `closed = true`. -/
theorem legacyUnfencedPostCloseMutation :
    ∃ (s : CoordinatorState),
      s.closed = true ∧
      (legacyCommitWaveWithoutCloseFence s).graphEpoch ≠ s.graphEpoch := by
  refine ⟨{ initCoordinator 7 15 with closed := true }, rfl, ?_⟩
  unfold legacyCommitWaveWithoutCloseFence initCoordinator
  dsimp only
  omega

/-! ==========================================================================
    PART B: BLUE-TEAM UNIFIED CROSS-PILLAR TRANSITIONS & PROOFS
    ========================================================================== -/

/-- Blue-Team Graph-Diff Wave Commit: requires open coordinator, disjoint valid ops,
    bounded retries, exact `waveEpoch == graphEpoch`, and staged proof; invalidates
    open silicon synthesis fence so kernels re-certify at the new graph epoch. -/
def safeCommitGraphDiffWave
    (s : CoordinatorState)
    (opCount retryCount waveEpoch : Nat)
    (disjointOk stagedProofOk : Bool) : CoordinatorState × Bool :=
  if s.closed = false ∧
     opCount >= 1 ∧ opCount <= maxWaveOps ∧
     retryCount <= maxWaveRetries ∧
     waveEpoch = s.graphEpoch ∧
     disjointOk = true ∧ stagedProofOk = true then
    ({ s with
         graphEpoch := s.graphEpoch + 1
         siliconFenceOpen := false }, true)
  else
    (s, false)

theorem safeCommitGraphDiffWave_preservesInv
    (s : CoordinatorState) (opCount retryCount waveEpoch : Nat)
    (disjointOk stagedProofOk : Bool)
    (hInv : CoordinatorInv s) :
    CoordinatorInv (safeCommitGraphDiffWave s opCount retryCount waveEpoch disjointOk stagedProofOk).1 := by
  unfold safeCommitGraphDiffWave
  split
  · rename_i hCond
    rcases hInv with ⟨hg, hr, hgod, hf, hsub, hcl, _⟩
    unfold CoordinatorInv
    dsimp only
    refine ⟨by omega, hr, hgod, hf, hsub, ?_, ?_⟩
    · intro _; rfl
    · intro h; cases h
  · exact hInv

/-- Blue-Team Surgical Causal-Cone Rewind: requires open coordinator and positive undone
    delta count; bumps `rewindEpoch` monotonically AND closes `siliconFenceOpen` (Defect M2
    effect fence) so every pre-rewind silicon kernel & residual frame is fenced out. -/
def safeRewindCausalCone (s : CoordinatorState) (undoneCount : Nat) : CoordinatorState × Bool :=
  if s.closed = false ∧ undoneCount > 0 then
    ({ s with
         rewindEpoch := s.rewindEpoch + 1
         siliconFenceOpen := false }, true)
  else
    (s, false)

theorem safeRewindCausalCone_bumpsRewindEpochAndClosesFence
    (s : CoordinatorState) (undoneCount : Nat)
    (hInv : CoordinatorInv s) (hOpen : s.closed = false) (hPos : undoneCount > 0) :
    let res := safeRewindCausalCone s undoneCount
    res.2 = true ∧
    res.1.rewindEpoch = s.rewindEpoch + 1 ∧
    res.1.siliconFenceOpen = false ∧
    CoordinatorInv res.1 := by
  unfold safeRewindCausalCone
  split
  · rcases hInv with ⟨hg, hr, hgod, hf, hsub, _, _⟩
    refine ⟨rfl, rfl, rfl, ?_⟩
    unfold CoordinatorInv
    dsimp only
    refine ⟨hg, by omega, hgod, hf, hsub, ?_, ?_⟩
    · intro _; rfl
    · intro h; cases h
  · rename_i hNeg
    exact False.elim (hNeg ⟨hOpen, hPos⟩)

theorem safeRewindCausalCone_preservesInv
    (s : CoordinatorState) (undoneCount : Nat) (hInv : CoordinatorInv s) :
    CoordinatorInv (safeRewindCausalCone s undoneCount).1 := by
  unfold safeRewindCausalCone
  split
  · rcases hInv with ⟨hg, hr, hgod, hf, hsub, _, _⟩
    unfold CoordinatorInv
    dsimp only
    refine ⟨hg, by omega, hgod, hf, hsub, ?_, ?_⟩
    · intro _; rfl
    · intro h; cases h
  · exact hInv

/-- Blue-Team Proof-Carrying Epistemic-to-Silicon Joint Synthesis Certification:
    requires open coordinator, verified fusion witness, bounds & alias safety,
    VSync `execUs <= 1500`, SLC `slcMib <= 24`, and zero past-fence mutations.
    Binds the certified kernel to the exact live triple `(graphEpoch, rewindEpoch, godelianEpoch)`. -/
def safeCertifySiliconKernel
    (s : CoordinatorState)
    (witnessOk boundsAliasOk : Bool)
    (execUs slcMib : Nat)
    (mutatesPastFence : Bool) : CoordinatorState × Bool :=
  if s.closed = false ∧
     witnessOk = true ∧ boundsAliasOk = true ∧
     execUs <= maxVsyncSliceUs ∧ slcMib <= maxSlcMib ∧
     mutatesPastFence = false then
    ({ s with
         siliconFenceOpen := true
         certGraphEpoch := s.graphEpoch
         certRewindEpoch := s.rewindEpoch
         certGodelianEpoch := s.godelianEpoch }, true)
  else
    (s, false)

theorem safeCertifySiliconKernel_preservesInv
    (s : CoordinatorState) (witnessOk boundsAliasOk : Bool)
    (execUs slcMib : Nat) (mutatesPastFence : Bool)
    (hInv : CoordinatorInv s) :
    CoordinatorInv (safeCertifySiliconKernel s witnessOk boundsAliasOk execUs slcMib mutatesPastFence).1 := by
  unfold safeCertifySiliconKernel
  split
  · rename_i hCond
    rcases hCond with ⟨hOpen, _, _, _, _, _⟩
    rcases hInv with ⟨hg, hr, hgod, hf, hsub, _, _⟩
    unfold CoordinatorInv
    dsimp only
    refine ⟨hg, hr, hgod, hf, hsub, ?_, ?_⟩
    · intro hCl; rw [hOpen] at hCl; cases hCl
    · intro _; exact ⟨rfl, rfl, rfl⟩
  · exact hInv

/-- Blue-Team Silicon Tile Execution Gate: requires open coordinator, open silicon fence,
    and exact triple-epoch match `(reqGraphEp, reqRewindEp, reqGodelianEp)`. -/
def safeExecuteSiliconTile
    (s : CoordinatorState)
    (reqGraphEp reqRewindEp reqGodelianEp : Nat) : CoordinatorState × Bool :=
  if s.closed = false ∧
     s.siliconFenceOpen = true ∧
     reqGraphEp = s.graphEpoch ∧
     reqRewindEp = s.rewindEpoch ∧
     reqGodelianEp = s.godelianEpoch then
    (s, true)
  else
    ({ s with staleSiliconBlocked := s.staleSiliconBlocked + 1 }, false)

theorem safeExecuteSiliconTile_rejectsAfterRewind
    (s : CoordinatorState) (undoneCount : Nat)
    (hOpen : s.closed = false) (hPos : undoneCount > 0) :
    let rew := (safeRewindCausalCone s undoneCount).1
    (safeExecuteSiliconTile rew s.graphEpoch s.rewindEpoch s.godelianEpoch).2 = false := by
  dsimp only
  unfold safeRewindCausalCone
  simp only [hOpen, hPos, and_self, ↓reduceIte]
  unfold safeExecuteSiliconTile
  dsimp only
  split
  · rename_i hCond
    rcases hCond with ⟨_, hFence, _, _, _⟩
    cases hFence
  · rfl

theorem safeExecuteSiliconTile_preservesInv
    (s : CoordinatorState) (reqGraphEp reqRewindEp reqGodelianEp : Nat)
    (hInv : CoordinatorInv s) :
    CoordinatorInv (safeExecuteSiliconTile s reqGraphEp reqRewindEp reqGodelianEp).1 := by
  unfold safeExecuteSiliconTile
  split
  · exact hInv
  · rcases hInv with ⟨hg, hr, hgod, hf, hsub, hcl, hfe⟩
    unfold CoordinatorInv
    dsimp only
    exact ⟨hg, hr, hgod, hf, hsub, hcl, hfe⟩

/-- Blue-Team Bijective Semantic Residual Transport Admission:
    requires open coordinator, exact `(graphEpoch, rewindEpoch)`, exact bijection
    `symPred + sentResidual = rawVal`, and MDL dominance `proofBits + resBits < rawBits`. -/
def safeAdmitSemanticResidual
    (s : CoordinatorState)
    (reqGraphEp reqRewindEp : Nat)
    (symPred rawVal sentResidual : Int)
    (proofBits resBits rawBits : Nat) : CoordinatorState × Bool :=
  if s.closed = false ∧
     reqGraphEp = s.graphEpoch ∧
     reqRewindEp = s.rewindEpoch ∧
     symPred + sentResidual = rawVal ∧
     proofBits + resBits < rawBits then
    (s, true)
  else
    ({ s with staleResidualBlocked := s.staleResidualBlocked + 1 }, false)

theorem safeAdmitSemanticResidual_requiresBijectionAndCurrentEpochs
    (s : CoordinatorState) (reqGraphEp reqRewindEp : Nat)
    (symPred rawVal sentResidual : Int) (proofBits resBits rawBits : Nat)
    (hOk : (safeAdmitSemanticResidual s reqGraphEp reqRewindEp symPred rawVal sentResidual proofBits resBits rawBits).2 = true) :
    s.closed = false ∧
    reqGraphEp = s.graphEpoch ∧
    reqRewindEp = s.rewindEpoch ∧
    symPred + sentResidual = rawVal ∧
    proofBits + resBits < rawBits := by
  unfold safeAdmitSemanticResidual at hOk
  split at hOk
  · rename_i hCond
    exact hCond
  · cases hOk

theorem safeAdmitSemanticResidual_preservesInv
    (s : CoordinatorState) (reqGraphEp reqRewindEp : Nat)
    (symPred rawVal sentResidual : Int) (proofBits resBits rawBits : Nat)
    (hInv : CoordinatorInv s) :
    CoordinatorInv (safeAdmitSemanticResidual s reqGraphEp reqRewindEp symPred rawVal sentResidual proofBits resBits rawBits).1 := by
  unfold safeAdmitSemanticResidual
  split
  · exact hInv
  · rcases hInv with ⟨hg, hr, hgod, hf, hsub, hcl, hfe⟩
    unfold CoordinatorInv
    dsimp only
    exact ⟨hg, hr, hgod, hf, hsub, hcl, hfe⟩

/-- Blue-Team Counterfactual Causal Refutation & Censorship Firewall:
    unverified peer clauses NEVER mutate `forbiddenMask` and increment `censorshipBlocked`;
    verified clauses grow `forbiddenMask` monotonically. -/
def safeRefuteMotif
    (s : CoordinatorState) (motifBit : Nat)
    (witnessVerified clauseNonEmpty : Bool) : CoordinatorState × Bool :=
  if s.closed = false then
    if witnessVerified = true ∧ clauseNonEmpty = true then
      ({ s with forbiddenMask := s.forbiddenMask ||| motifBit }, true)
    else
      ({ s with censorshipBlocked := s.censorshipBlocked + 1 }, false)
  else
    (s, false)

theorem safeRefuteMotif_zeroCensorshipOnUnverified
    (s : CoordinatorState) (motifBit : Nat) (clauseNonEmpty : Bool) :
    (safeRefuteMotif s motifBit false clauseNonEmpty).1.forbiddenMask = s.forbiddenMask ∧
    (safeRefuteMotif s motifBit false clauseNonEmpty).2 = false := by
  unfold safeRefuteMotif
  split
  · split
    · rename_i hCond; cases hCond.1
    · exact ⟨rfl, rfl⟩
  · exact ⟨rfl, rfl⟩

theorem safeRefuteMotif_preservesInv
    (s : CoordinatorState) (motifBit : Nat)
    (witnessVerified clauseNonEmpty : Bool) (hInv : CoordinatorInv s) :
    CoordinatorInv (safeRefuteMotif s motifBit witnessVerified clauseNonEmpty).1 := by
  unfold safeRefuteMotif
  split
  · split
    · rcases hInv with ⟨hg, hr, hgod, hf, hsub, hcl, hfe⟩
      unfold CoordinatorInv; dsimp only
      exact ⟨hg, hr, hgod, hf, hsub, hcl, hfe⟩
    · rcases hInv with ⟨hg, hr, hgod, hf, hsub, hcl, hfe⟩
      unfold CoordinatorInv; dsimp only
      exact ⟨hg, hr, hgod, hf, hsub, hcl, hfe⟩
  · exact hInv

/-- Blue-Team Inductively Sound Verifier Tactic Evolution:
    admits `tacticMask` ONLY when `refinementProved = true` and `tacticMask ⊆ rootTcbMask`,
    preserving `fastOracleMask ⊆ rootTcbMask` unconditionally. -/
def safeEvolveVerifierTactic
    (s : CoordinatorState) (tacticMask : Nat) (refinementProved : Bool) : CoordinatorState × Bool :=
  if s.closed = false ∧ refinementProved = true ∧ (tacticMask &&& s.rootTcbMask) = tacticMask then
    ({ s with fastOracleMask := s.fastOracleMask ||| tacticMask }, true)
  else
    ({ s with rewardHacksBlocked := s.rewardHacksBlocked + 1 }, false)

theorem safeEvolveVerifierTactic_preservesTcbSoundness
    (s : CoordinatorState) (tacticMask : Nat) (refinementProved : Bool)
    (hInv : CoordinatorInv s) :
    CoordinatorInv (safeEvolveVerifierTactic s tacticMask refinementProved).1 := by
  unfold safeEvolveVerifierTactic
  split
  · rename_i hCond
    rcases hCond with ⟨_, _, hSubTactic⟩
    rcases hInv with ⟨hg, hr, hgod, hf, hsub, hcl, hfe⟩
    unfold CoordinatorInv
    dsimp only
    exact ⟨hg, hr, hgod, hf, maskSubset_lor hsub hSubTactic, hcl, hfe⟩
  · rcases hInv with ⟨hg, hr, hgod, hf, hsub, hcl, hfe⟩
    unfold CoordinatorInv
    dsimp only
    exact ⟨hg, hr, hgod, hf, hsub, hcl, hfe⟩

/-- Blue-Team Sovereign Godelian Root-Epoch Amendment:
    advances `godelianEpoch` ONLY when open and `humanSigned = true`, AND closes
    `siliconFenceOpen` so pre-amendment silicon kernels must re-certify under the new root epoch. -/
def safeAdvanceGodelianEpoch (s : CoordinatorState) (humanSigned : Bool) : CoordinatorState × Bool :=
  if s.closed = false ∧ humanSigned = true then
    ({ s with
         godelianEpoch := s.godelianEpoch + 1
         siliconFenceOpen := false }, true)
  else
    (s, false)

theorem safeAdvanceGodelianEpoch_preservesInvAndRequiresHumanSign
    (s : CoordinatorState) (humanSigned : Bool) (hInv : CoordinatorInv s) :
    CoordinatorInv (safeAdvanceGodelianEpoch s humanSigned).1 ∧
    (humanSigned = false → (safeAdvanceGodelianEpoch s humanSigned).1.godelianEpoch = s.godelianEpoch) := by
  constructor
  · unfold safeAdvanceGodelianEpoch
    split
    · rcases hInv with ⟨hg, hr, hgod, hf, hsub, _, _⟩
      unfold CoordinatorInv; dsimp only
      refine ⟨hg, hr, by omega, hf, hsub, ?_, ?_⟩
      · intro _; rfl
      · intro h; cases h
    · exact hInv
  · intro hNo
    unfold safeAdvanceGodelianEpoch
    split
    · rename_i hCond; rw [hNo] at hCond; cases hCond.2
    · rfl

/-- Blue-Team Depth-Adaptive Early-Exit Gate: enforces open coordinator, recurrent sync,
    `0 <= sliceUs <= 1500`, `0 <= remPerturb <= maxPerturbBound`, and strict Lipschitz margin
    `zOne - zTwo > 2 * remPerturb`. -/
def safeDepthAdaptiveExit
    (s : CoordinatorState)
    (zOne zTwo remPerturb sliceUs : Int)
    (recurrentSynced : Bool) : Bool :=
  decide (s.closed = false ∧
          recurrentSynced = true ∧
          sliceUs >= 0 ∧ sliceUs <= maxVsyncSliceUs ∧
          remPerturb >= 0 ∧ remPerturb <= maxPerturbBound ∧
          zOne - zTwo > 2 * remPerturb)

theorem safeDepthAdaptiveExit_impliesStrictArgmaxMargin
    (s : CoordinatorState) (zOne zTwo remPerturb sliceUs : Int) (recurrentSynced : Bool)
    (hCert : safeDepthAdaptiveExit s zOne zTwo remPerturb sliceUs recurrentSynced = true) :
    s.closed = false ∧
    sliceUs >= 0 ∧ sliceUs <= maxVsyncSliceUs ∧
    remPerturb >= 0 ∧ zOne > zTwo := by
  unfold safeDepthAdaptiveExit at hCert
  simp only [decide_eq_true_eq] at hCert
  rcases hCert with ⟨hOpen, _, hSlLo, hSlHi, hRpLo, _, hMargin⟩
  exact ⟨hOpen, hSlLo, hSlHi, hRpLo, by omega⟩

/-- Blue-Team Exact-Once Atomic Shutdown Fence: closes coordinator and drops `siliconFenceOpen`. -/
def safeCloseCoordinator (s : CoordinatorState) : CoordinatorState :=
  { s with
      closed := true
      siliconFenceOpen := false }

theorem safeCloseCoordinator_idempotentAndFreezesAll
    (s : CoordinatorState) (hInv : CoordinatorInv s) :
    CoordinatorInv (safeCloseCoordinator s) ∧
    safeCloseCoordinator (safeCloseCoordinator s) = safeCloseCoordinator s ∧
    (safeCommitGraphDiffWave (safeCloseCoordinator s) 1 0 (safeCloseCoordinator s).graphEpoch true true).2 = false ∧
    (safeRewindCausalCone (safeCloseCoordinator s) 1).2 = false ∧
    (safeCertifySiliconKernel (safeCloseCoordinator s) true true 500 12 false).2 = false ∧
    (safeAdvanceGodelianEpoch (safeCloseCoordinator s) true).2 = false := by
  refine ⟨?_, rfl, ?_, ?_, ?_, ?_⟩
  · rcases hInv with ⟨hg, hr, hgod, hf, hsub, _, _⟩
    unfold CoordinatorInv safeCloseCoordinator; dsimp only
    refine ⟨hg, hr, hgod, hf, hsub, ?_, ?_⟩
    · intro _; rfl
    · intro h; cases h
  · unfold safeCommitGraphDiffWave safeCloseCoordinator; dsimp only; rfl
  · unfold safeRewindCausalCone safeCloseCoordinator; dsimp only; rfl
  · unfold safeCertifySiliconKernel safeCloseCoordinator; dsimp only; rfl
  · unfold safeAdvanceGodelianEpoch safeCloseCoordinator; dsimp only; rfl

/-- Unified cross-pillar operational actions. -/
inductive CrossPillarAction where
  | commitWave (opCount retryCount waveEpoch : Nat) (disjointOk stagedProofOk : Bool)
  | rewindCone (undoneCount : Nat)
  | certifySilicon (witnessOk boundsAliasOk : Bool) (execUs slcMib : Nat) (mutatesPastFence : Bool)
  | executeSilicon (reqGraphEp reqRewindEp reqGodelianEp : Nat)
  | admitResidual (reqGraphEp reqRewindEp : Nat) (symPred rawVal sentRes : Int) (proofBits resBits rawBits : Nat)
  | refuteMotif (motifBit : Nat) (witnessVerified clauseNonEmpty : Bool)
  | evolveVerifier (tacticMask : Nat) (refinementProved : Bool)
  | advanceGodelian (humanSigned : Bool)
  | closeCoordinator

def applyCrossPillarAction (s : CoordinatorState) (act : CrossPillarAction) : CoordinatorState :=
  match act with
  | .commitWave oc rc we d p => (safeCommitGraphDiffWave s oc rc we d p).1
  | .rewindCone u => (safeRewindCausalCone s u).1
  | .certifySilicon w ba eu sm mf => (safeCertifySiliconKernel s w ba eu sm mf).1
  | .executeSilicon ge re gge => (safeExecuteSiliconTile s ge re gge).1
  | .admitResidual ge re sp rv sr pb rb rawb => (safeAdmitSemanticResidual s ge re sp rv sr pb rb rawb).1
  | .refuteMotif mb wv cne => (safeRefuteMotif s mb wv cne).1
  | .evolveVerifier tm rp => (safeEvolveVerifierTactic s tm rp).1
  | .advanceGodelian hs => (safeAdvanceGodelianEpoch s hs).1
  | .closeCoordinator => safeCloseCoordinator s

theorem applyCrossPillarAction_preservesInv
    (s : CoordinatorState) (act : CrossPillarAction) (hInv : CoordinatorInv s) :
    CoordinatorInv (applyCrossPillarAction s act) := by
  cases act with
  | commitWave oc rc we d p => exact safeCommitGraphDiffWave_preservesInv s oc rc we d p hInv
  | rewindCone u => exact safeRewindCausalCone_preservesInv s u hInv
  | certifySilicon w ba eu sm mf => exact safeCertifySiliconKernel_preservesInv s w ba eu sm mf hInv
  | executeSilicon ge re gge => exact safeExecuteSiliconTile_preservesInv s ge re gge hInv
  | admitResidual ge re sp rv sr pb rb rawb =>
      exact safeAdmitSemanticResidual_preservesInv s ge re sp rv sr pb rb rawb hInv
  | refuteMotif mb wv cne => exact safeRefuteMotif_preservesInv s mb wv cne hInv
  | evolveVerifier tm rp => exact safeEvolveVerifierTactic_preservesTcbSoundness s tm rp hInv
  | advanceGodelian hs => exact (safeAdvanceGodelianEpoch_preservesInvAndRequiresHumanSign s hs hInv).1
  | closeCoordinator => exact (safeCloseCoordinator_idempotentAndFreezesAll s hInv).1

theorem crossPillarTrace_preservesInv
    (s : CoordinatorState) (trace : List CrossPillarAction) (hInv : CoordinatorInv s) :
    CoordinatorInv (trace.foldl applyCrossPillarAction s) := by
  induction trace generalizing s with
  | nil => exact hInv
  | cons a rest ih =>
    exact ih (applyCrossPillarAction s a) (applyCrossPillarAction_preservesInv s a hInv)

end FrontierGovernanceCrossPillarSafety
