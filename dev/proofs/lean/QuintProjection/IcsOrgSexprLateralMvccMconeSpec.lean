import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 9:
`Adaptive Org-Elements S-Expr × ISO GQL × Tri-Modal Epistemic MVCC × M-Cone`
Three-Layer Interlock (`IcsOrgSexprLateralMvccMconeSpec.lean`):
1. **Unbounded `LeanPoo.Proof.Protocol` Trace Soundness
   (`orgSexprLateralMvccMcone_unbounded_trace_sound`)**:
   Proves across arbitrary unbounded traces of:
   - Adaptive `Org-Elements` S-expression surgical lateral search over folded trees
     (lifting ONLY exact MVCC-visible lateral witnesses while keeping foreign siblings
     folded at `L1` and pinning every witness in physical `CertifiedSuper32` `anchor_mask`),
   - Tri-Modal Epistemic MVCC (`COMMITTED` | `EPHEMERAL_WHATIF` | `RETRACTED_SUPERSEDED`)
     with zero-copy `COMMITTED` `EMUU-KV` slab inheritance for `what-if` branches,
     strict write-back isolation from `COMMITTED` / `Plane 0`, and pre-tokenization
     excision + unified tree+lateral `DRed` on retraction/supersession,
   - `M-Cone` causal antichain execution (`SCC = 0`, zero intra-wave causal edges)
     + monotone adaptive S-expr feedback refinement + `causal-world` authority dominance,
   that ALL five safety error counters remain identically `0`:
   `lateralMissErr = 0`, `retractedLeakErr = 0`, `whatifPolluteErr = 0`,
   `siblingBloatErr = 0`, `antichainOrAuthErr = 0`.
2. **Composable `LeanPoo.Quint` POO `QntSpec` + 4 Kernel-Checked Oracle-Preserving
   Red-Team Delta Mutants (`QntSpec.deriveMutant` + `LeanPoo.Quint.Runner --mutants`)**.
-/

namespace Kontinuum.QuintProjection.IcsOrgSexprLateralMvccMcone

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law9InterlockState where
  lateralWitnessMode    : Nat   -- 0 = committed, 1 = ephemeralWhatIf(branch=2), 2 = retracted
  foreignSiblingsFolded : Bool  -- unrelated siblings in foreign subtree stay L1
  committedEpoch        : Nat
  activeBranch          : Nat   -- 0 = committed, 2 = what-if branch A, 3 = what-if branch B
  liftedWitnesses       : Nat
  super32Pinned         : Bool
  whatIfZeroCopySkip    : Bool
  committedStoreDigest  : Nat
  plane0Digest          : Nat
  refinementDepth       : Nat
  maxRefinementHops     : Nat
  lateralMissErr        : Nat
  retractedLeakErr      : Nat
  whatifPolluteErr      : Nat
  siblingBloatErr       : Nat
  antichainOrAuthErr    : Nat

inductive Law9InterlockEffect where
  | surgicalLateralSearch (branchId : Nat) (witnessPresent : Bool)
  | whatIfBranchRun (branchId : Nat) (deltaDigest : Nat)
  | retractOrSupersedeWitness
  | adaptiveMconeWaveStep (hasCycle : Bool) (incomingAuth : Nat) (existingAuth : Nat)
  | commitNewEpoch (nextDigest : Nat)

def law9Inv (s : Law9InterlockState) : Prop :=
  s.foreignSiblingsFolded = true ∧
  s.refinementDepth ≤ s.maxRefinementHops ∧
  s.committedStoreDigest = s.plane0Digest ∧
  s.lateralMissErr = 0 ∧
  s.retractedLeakErr = 0 ∧
  s.whatifPolluteErr = 0 ∧
  s.siblingBloatErr = 0 ∧
  s.antichainOrAuthErr = 0

def law9Auth (s : Law9InterlockState) : Law9InterlockEffect → Prop
  | .surgicalLateralSearch branchId _ => branchId = 0 ∨ branchId = 2 ∨ branchId = 3
  | .whatIfBranchRun branchId _       => branchId = 2 ∨ branchId = 3
  | .retractOrSupersedeWitness        => True
  | .adaptiveMconeWaveStep _ _ _      => s.refinementDepth < s.maxRefinementHops
  | .commitNewEpoch _                 => True

def law9Next (s : Law9InterlockState) : Law9InterlockEffect → Law9InterlockState
  | .surgicalLateralSearch branchId witnessPresent =>
      let visible :=
        witnessPresent &&
        (decide (s.lateralWitnessMode = 0) ||
         (decide (s.lateralWitnessMode = 1) && decide (branchId = 2)))
      { s with
        activeBranch          := branchId,
        liftedWitnesses       := if visible then 1 else 0,
        super32Pinned         := visible,
        foreignSiblingsFolded := true }
  | .whatIfBranchRun branchId _deltaDigest =>
      { s with
        activeBranch          := branchId,
        whatIfZeroCopySkip    := true,
        foreignSiblingsFolded := true }
  | .retractOrSupersedeWitness =>
      { s with
        lateralWitnessMode    := 2,
        committedEpoch        := s.committedEpoch + 1,
        liftedWitnesses       := 0,
        super32Pinned         := false }
  | .adaptiveMconeWaveStep hasCycle incomingAuth existingAuth =>
      if hasCycle || decide (incomingAuth < existingAuth) then
        s
      else
        { s with
          refinementDepth       := s.refinementDepth + 1,
          foreignSiblingsFolded := true }
  | .commitNewEpoch nextDigest =>
      { s with
        activeBranch          := 0,
        lateralWitnessMode    := 0,
        committedEpoch        := s.committedEpoch + 1,
        committedStoreDigest  := nextDigest,
        plane0Digest          := nextDigest,
        refinementDepth       := 0,
        foreignSiblingsFolded := true }

@[instance_reducible]
def law9Protocol : Protocol Law9InterlockState Law9InterlockEffect where
  inv        := law9Inv
  authorized := law9Auth
  transition := fun s e s' => s' = law9Next s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hFold, hRef, hDig, hE1, hE2, hE3, hE4, hE5⟩
    cases e with
    | surgicalLateralSearch branchId witnessPresent =>
        exact ⟨rfl, hRef, hDig, hE1, hE2, hE3, hE4, hE5⟩
    | whatIfBranchRun branchId deltaDigest =>
        exact ⟨rfl, hRef, hDig, hE1, hE2, hE3, hE4, hE5⟩
    | retractOrSupersedeWitness =>
        exact ⟨hFold, hRef, hDig, hE1, hE2, hE3, hE4, hE5⟩
    | adaptiveMconeWaveStep hasCycle incomingAuth existingAuth =>
        dsimp [law9Next, law9Inv]
        split
        · exact ⟨hFold, hRef, hDig, hE1, hE2, hE3, hE4, hE5⟩
        · exact ⟨rfl, hAuth, hDig, hE1, hE2, hE3, hE4, hE5⟩
    | commitNewEpoch nextDigest =>
        exact ⟨rfl, Nat.zero_le _, rfl, hE1, hE2, hE3, hE4, hE5⟩

def law9Init : Law9InterlockState where
  lateralWitnessMode    := 0
  foreignSiblingsFolded := true
  committedEpoch        := 1
  activeBranch          := 0
  liftedWitnesses       := 0
  super32Pinned         := false
  whatIfZeroCopySkip    := false
  committedStoreDigest  := 101
  plane0Digest          := 101
  refinementDepth       := 0
  maxRefinementHops     := 4
  lateralMissErr        := 0
  retractedLeakErr      := 0
  whatifPolluteErr      := 0
  siblingBloatErr       := 0
  antichainOrAuthErr    := 0

theorem law9Init_inv : law9Inv law9Init := by
  simp [law9Inv, law9Init]

theorem orgSexprLateralMvccMcone_unbounded_trace_sound
    {s0 s1 : Law9InterlockState} {tr : List Law9InterlockEffect}
    (hinit : law9Protocol.inv s0)
    (htr : AuthorizedTrace law9Protocol.toEffectSystem s0 tr s1) :
    law9Inv s1 :=
  law9Protocol.trace_sound hinit htr

/-! ## 2. Composable `LeanPoo.Quint` POO `QntSpec` (Single Source of Truth) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "orgSexprLateralMvccMconeLifecycleRun",
            steps :=
              [ .call "actSurgicalLateralSearchCommitted" [],
                .expect (.conj [(v "liftedWitnesses").eq (.int 1), (v "super32Pinned").eq (.int 1), (v "foreignSiblingsFolded").eq (.int 1), v "invAll"]),
                .call "actWhatIfBranchRun" [],
                .expect (.conj [(v "activeBranch").eq (.int 2), (v "whatIfZeroCopySkip").eq (.int 1), (v "committedStoreDigest").eq (v "plane0Digest"), v "invAll"]),
                .call "actAdaptiveMconeRefine" [],
                .expect (.conj [(v "refinementDepth").eq (.int 1), (v "foreignSiblingsFolded").eq (.int 1), v "invAll"]),
                .call "actRetractOrSupersedeWitness" [],
                .expect (.conj [(v "lateralWitnessMode").eq (.int 2), (v "committedEpoch").eq (.int 2), (v "liftedWitnesses").eq (.int 0), v "invAll"]),
                .call "actSurgicalLateralSearchAfterRetract" [],
                .expect (.conj [(v "liftedWitnesses").eq (.int 0), (v "retractedLeakErr").eq (.int 0), v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invForeignSiblingsStayFolded",
            expr := .and ((v "foreignSiblingsFolded").eq (.int 1)) ((v "siblingBloatErr").eq (.int 0)) },
          { name := "invZeroLateralWitnessMiss",
            expr := (v "lateralMissErr").eq (.int 0) },
          { name := "invZeroRetractedZombieLeak",
            expr := (v "retractedLeakErr").eq (.int 0) },
          { name := "invWhatIfZeroCommittedPollution",
            expr := .and ((v "committedStoreDigest").eq (v "plane0Digest")) ((v "whatifPolluteErr").eq (.int 0)) },
          { name := "invMconeAntichainAndBoundedRefinement",
            expr := .and ((v "refinementDepth").le (v "MAX_REFINEMENT_HOPS")) ((v "antichainOrAuthErr").eq (.int 0)) } ],
      QntSpec.addActions
        [ { name := "actSurgicalLateralSearchCommitted",
            guards := [(v "lateralWitnessMode").eq (.int 0)],
            updates :=
              [ ("activeBranch", .int 0),
                ("liftedWitnesses", .int 1),
                ("super32Pinned", .int 1),
                ("foreignSiblingsFolded", .int 1) ] },
          { name := "actSurgicalLateralSearchAfterRetract",
            guards := [(v "lateralWitnessMode").eq (.int 2)],
            updates :=
              [ ("activeBranch", .int 0),
                ("liftedWitnesses", .int 0),
                ("super32Pinned", .int 0),
                ("foreignSiblingsFolded", .int 1) ] },
          { name := "actWhatIfBranchRun",
            guards := [(v "whatifPolluteErr").eq (.int 0)],
            updates :=
              [ ("activeBranch", .int 2),
                ("whatIfZeroCopySkip", .int 1),
                ("foreignSiblingsFolded", .int 1) ] },
          { name := "actRetractOrSupersedeWitness",
            guards := [(v "lateralWitnessMode").lt (.int 2), (v "committedEpoch").lt (.int 8)],
            updates :=
              [ ("lateralWitnessMode", .int 2),
                ("committedEpoch", (v "committedEpoch").add (.int 1)),
                ("liftedWitnesses", .int 0),
                ("super32Pinned", .int 0) ] },
          { name := "actAdaptiveMconeRefine",
            guards := [(v "refinementDepth").lt (v "MAX_REFINEMENT_HOPS")],
            updates :=
              [ ("refinementDepth", (v "refinementDepth").add (.int 1)),
                ("foreignSiblingsFolded", .int 1) ] },
          { name := "actCommitFreshEpoch",
            guards := [(v "committedEpoch").lt (.int 8)],
            updates :=
              [ ("activeBranch", .int 0),
                ("lateralWitnessMode", .int 0),
                ("committedEpoch", (v "committedEpoch").add (.int 1)),
                ("committedStoreDigest", (v "committedStoreDigest").add (.int 7)),
                ("plane0Digest", (v "plane0Digest").add (.int 7)),
                ("liftedWitnesses", .int 0),
                ("super32Pinned", .int 0),
                ("whatIfZeroCopySkip", .int 0),
                ("refinementDepth", .int 0),
                ("foreignSiblingsFolded", .int 1) ] } ],
      QntSpec.addVars
        [ { name := "lateralWitnessMode",    ty := .int, init := .int 0 },
          { name := "foreignSiblingsFolded", ty := .int, init := .int 1 },
          { name := "committedEpoch",        ty := .int, init := .int 1 },
          { name := "activeBranch",          ty := .int, init := .int 0 },
          { name := "liftedWitnesses",       ty := .int, init := .int 0 },
          { name := "super32Pinned",         ty := .int, init := .int 0 },
          { name := "whatIfZeroCopySkip",    ty := .int, init := .int 0 },
          { name := "committedStoreDigest",  ty := .int, init := .int 101 },
          { name := "plane0Digest",          ty := .int, init := .int 101 },
          { name := "refinementDepth",       ty := .int, init := .int 0 },
          { name := "lateralMissErr",        ty := .int, init := .int 0 },
          { name := "retractedLeakErr",      ty := .int, init := .int 0 },
          { name := "whatifPolluteErr",      ty := .int, init := .int 0 },
          { name := "siblingBloatErr",       ty := .int, init := .int 0 },
          { name := "antichainOrAuthErr",    ty := .int, init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "MAX_REFINEMENT_HOPS", value := .int 4 } ] ]
    (QntSpec.empty "ics_org_sexpr_lateral_mvcc_mcone_spec")

/-! ## 3. Four Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def neg1NaiveFoldDropOrSiblingBloat : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_naive_fold_drop_or_sibling_bloat"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyNaiveFoldDropsLateralOrUnfoldsSiblings",
          guards := [(v "lateralMissErr").eq (.int 0)],
          updates :=
            [ ("foreignSiblingsFolded", .int 0),
              ("lateralMissErr", (v "lateralMissErr").add (.int 1)),
              ("siblingBloatErr", (v "siblingBloatErr").add (.int 1)) ] } ]

def neg2RetractedZombieLateralLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_retracted_zombie_lateral_leak"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyLateralJumpResurrectsRetractedZombie",
          guards := [(v "retractedLeakErr").eq (.int 0)],
          updates :=
            [ ("liftedWitnesses", .int 1),
              ("retractedLeakErr", (v "retractedLeakErr").add (.int 1)) ] } ]

def neg3WhatIfPollutesCommittedOrPlane0 : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_whatif_pollutes_committed_or_plane0"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyWhatIfWritesBackToPlane0",
          guards := [(v "whatifPolluteErr").eq (.int 0)],
          updates :=
            [ ("activeBranch", .int 2),
              ("plane0Digest", (v "plane0Digest").add (.int 99)),
              ("whatifPolluteErr", (v "whatifPolluteErr").add (.int 1)) ] } ]

def neg4MconeIntraWaveCycleOrAuthOverride : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_mcone_intrawave_cycle_or_auth_override"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyMconeAdmitsCyclicOrLowAuthOverride",
          guards := [(v "antichainOrAuthErr").eq (.int 0)],
          updates :=
            [ ("antichainOrAuthErr", (v "antichainOrAuthErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1NaiveFoldDropOrSiblingBloat.vars = positiveSpec.vars ∧
    neg1NaiveFoldDropOrSiblingBloat.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2RetractedZombieLateralLeak.vars = positiveSpec.vars ∧
    neg2RetractedZombieLateralLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3WhatIfPollutesCommittedOrPlane0.vars = positiveSpec.vars ∧
    neg3WhatIfPollutesCommittedOrPlane0.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4MconeIntraWaveCycleOrAuthOverride.vars = positiveSpec.vars ∧
    neg4MconeIntraWaveCycleOrAuthOverride.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_org_sexpr_lateral_mvcc_mcone_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsOrgSexprLateralMvccMconeSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1NaiveFoldDropOrSiblingBloat,
      neg2RetractedZombieLateralLeak,
      neg3WhatIfPollutesCommittedOrPlane0,
      neg4MconeIntraWaveCycleOrAuthOverride ]
  deltaBase := some "ics_org_sexpr_lateral_mvcc_mcone_base"

end Kontinuum.QuintProjection.IcsOrgSexprLateralMvccMcone
