import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 25:
`Multi-Stratum Virtual EMUU-KV Compositional Stitching, Shared-Root Prefix
Reuse, Cross-Stratum Super32 Multi-Anchor Protection & Transitive DRed
Composed-Cone Invalidation Over Real > 1M Contexts`
(`IcsMultiStratumVirtualEmmuKvCompositionSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsMultiStratumVirtualEmmuKvComposition

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law25State where
  activeUmaUnits          : Nat
  maxUmaUnits             : Nat
  stageCapUnits           : Nat
  maxStageUnits           : Nat
  allocatedGpuUnits       : Nat
  freedGpuUnits           : Nat
  speculativeGpuUnits     : Nat
  cachedComposedCones     : Nat
  maxCachedCones          : Nat
  exactComposedHits       : Nat
  sharedPrefixStitches    : Nat
  coldConeCompositions    : Nat
  pinnedAnchorCoverageOps : Nat
  transitiveDefeatPurges  : Nat
  epochFencePurges        : Nat
  fgDiskReadUnitsOnHit    : Nat
  ropePhaseErr            : Nat
  gdnSpliceErr            : Nat
  defeatedConeAdmitErr    : Nat
  staleOrForeignConeErr   : Nat
  unpinnedAnchorErr       : Nat
  c4OrderErr              : Nat

inductive Law25Effect where
  | composeColdConeAndMemoize
  | stitchSharedPrefixPlusDelta
  | mountExactComposedPoolHit1Cb
  | transitiveDefeatPurgeOneCone
  | bumpEpochFencePurgeAllCones
  | releaseAllZeroLeak

def law25Inv (s : Law25State) : Prop :=
  s.activeUmaUnits ≤ s.maxUmaUnits ∧
  s.stageCapUnits ≤ s.maxStageUnits ∧
  s.allocatedGpuUnits = s.activeUmaUnits + s.stageCapUnits + s.freedGpuUnits ∧
  s.speculativeGpuUnits = 0 ∧
  s.cachedComposedCones ≤ s.maxCachedCones ∧
  s.fgDiskReadUnitsOnHit = 0 ∧
  s.ropePhaseErr = 0 ∧
  s.gdnSpliceErr = 0 ∧
  s.defeatedConeAdmitErr = 0 ∧
  s.staleOrForeignConeErr = 0 ∧
  s.unpinnedAnchorErr = 0 ∧
  s.c4OrderErr = 0

def law25Auth (s : Law25State) : Law25Effect → Prop
  | .composeColdConeAndMemoize =>
      s.cachedComposedCones < s.maxCachedCones
  | .stitchSharedPrefixPlusDelta =>
      s.cachedComposedCones < s.maxCachedCones ∧ s.maxStageUnits ≥ 1
  | .mountExactComposedPoolHit1Cb =>
      s.cachedComposedCones ≥ 1 ∧ s.maxStageUnits ≥ 1
  | .transitiveDefeatPurgeOneCone =>
      s.cachedComposedCones ≥ 1
  | .bumpEpochFencePurgeAllCones => True
  | .releaseAllZeroLeak => True

def law25Step (s : Law25State) : Law25Effect → Law25State
  | .composeColdConeAndMemoize =>
      { s with
        cachedComposedCones := s.cachedComposedCones + 1,
        coldConeCompositions := s.coldConeCompositions + 1,
        pinnedAnchorCoverageOps := s.pinnedAnchorCoverageOps + 1 }
  | .stitchSharedPrefixPlusDelta =>
      if s.stageCapUnits = 0 then
        { s with
          stageCapUnits := 1,
          allocatedGpuUnits := s.allocatedGpuUnits + 1,
          cachedComposedCones := s.cachedComposedCones + 1,
          sharedPrefixStitches := s.sharedPrefixStitches + 1,
          pinnedAnchorCoverageOps := s.pinnedAnchorCoverageOps + 1 }
      else
        { s with
          cachedComposedCones := s.cachedComposedCones + 1,
          sharedPrefixStitches := s.sharedPrefixStitches + 1,
          pinnedAnchorCoverageOps := s.pinnedAnchorCoverageOps + 1 }
  | .mountExactComposedPoolHit1Cb =>
      if s.stageCapUnits = 0 then
        { s with
          stageCapUnits := 1,
          allocatedGpuUnits := s.allocatedGpuUnits + 1,
          exactComposedHits := s.exactComposedHits + 1,
          pinnedAnchorCoverageOps := s.pinnedAnchorCoverageOps + 1 }
      else
        { s with
          exactComposedHits := s.exactComposedHits + 1,
          pinnedAnchorCoverageOps := s.pinnedAnchorCoverageOps + 1 }
  | .transitiveDefeatPurgeOneCone =>
      { s with
        cachedComposedCones := s.cachedComposedCones - 1,
        transitiveDefeatPurges := s.transitiveDefeatPurges + 1 }
  | .bumpEpochFencePurgeAllCones =>
      { s with
        cachedComposedCones := 0,
        epochFencePurges := s.epochFencePurges + 1 }
  | .releaseAllZeroLeak =>
      { s with
        activeUmaUnits := 0,
        stageCapUnits := 0,
        freedGpuUnits := s.freedGpuUnits + s.activeUmaUnits + s.stageCapUnits,
        cachedComposedCones := 0 }

def law25Init : Law25State :=
  { activeUmaUnits          := 0,
    maxUmaUnits             := 2,
    stageCapUnits           := 0,
    maxStageUnits           := 1,
    allocatedGpuUnits       := 0,
    freedGpuUnits           := 0,
    speculativeGpuUnits     := 0,
    cachedComposedCones     := 0,
    maxCachedCones          := 4,
    exactComposedHits       := 0,
    sharedPrefixStitches    := 0,
    coldConeCompositions    := 0,
    pinnedAnchorCoverageOps := 0,
    transitiveDefeatPurges  := 0,
    epochFencePurges        := 0,
    fgDiskReadUnitsOnHit    := 0,
    ropePhaseErr            := 0,
    gdnSpliceErr            := 0,
    defeatedConeAdmitErr    := 0,
    staleOrForeignConeErr   := 0,
    unpinnedAnchorErr       := 0,
    c4OrderErr              := 0 }

@[instance_reducible]
def law25Protocol : Protocol Law25State Law25Effect where
  inv := law25Inv
  authorized := law25Auth
  transition := fun s e s' => s' = law25Step s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    cases e with
    | composeColdConeAndMemoize =>
        simp only [law25Step, law25Inv, law25Auth] at hAuth ⊢
        exact ⟨h1, h2, h3, h4, by omega, h6, h7, h8, h9, h10, h11, h12⟩
    | stitchSharedPrefixPlusDelta =>
        simp only [law25Step, law25Inv, law25Auth] at hAuth ⊢
        split
        · dsimp only
          exact ⟨h1, by omega, by omega, h4, by omega, h6, h7, h8, h9, h10, h11, h12⟩
        · dsimp only
          exact ⟨h1, h2, h3, h4, by omega, h6, h7, h8, h9, h10, h11, h12⟩
    | mountExactComposedPoolHit1Cb =>
        simp only [law25Step, law25Inv, law25Auth] at hAuth ⊢
        split
        · dsimp only
          exact ⟨h1, by omega, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
        · dsimp only
          exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    | transitiveDefeatPurgeOneCone =>
        simp only [law25Step, law25Inv, law25Auth] at hAuth ⊢
        exact ⟨h1, h2, h3, h4, by omega, h6, h7, h8, h9, h10, h11, h12⟩
    | bumpEpochFencePurgeAllCones =>
        simp only [law25Step, law25Inv]
        exact ⟨h1, h2, h3, h4, Nat.zero_le _, h6, h7, h8, h9, h10, h11, h12⟩
    | releaseAllZeroLeak =>
        simp only [law25Step, law25Inv]
        exact ⟨Nat.zero_le _, Nat.zero_le _, by omega, h4, Nat.zero_le _,
               h6, h7, h8, h9, h10, h11, h12⟩

theorem law25Init_inv : law25Inv law25Init := by
  refine ⟨by decide, by decide, rfl, by decide, by decide,
          rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem law25_trace_soundness
    {s0 s1 : Law25State} {tr : List Law25Effect}
    (hinit : law25Protocol.inv s0)
    (htr : AuthorizedTrace law25Protocol.toEffectSystem s0 tr s1) :
    law25Inv s1 :=
  law25Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec & 7 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "multiStratumSharedPrefixStitchDefeatAndZeroLeakTest",
            steps :=
              [ .call "composeColdConeAndMemoize" [],
                .call "stitchSharedPrefixFirstStage" [],
                .call "mountExactComposedPoolHitReuseStage" [],
                .call "transitiveDefeatPurgeOneCone" [],
                .call "stitchSharedPrefixReuseStage" [],
                .call "bumpEpochFencePurgeAllCones" [],
                .call "releaseAllZeroLeak" [],
                .expect (.conj [(v "coldConeCompositions").eq (.int 1),
                                (v "sharedPrefixStitches").eq (.int 2),
                                (v "exactComposedHits").eq (.int 1),
                                (v "transitiveDefeatPurges").eq (.int 1),
                                (v "pinnedAnchorCoverageOps").eq (.int 4),
                                (v "ropePhaseErr").eq (.int 0),
                                (v "gdnSpliceErr").eq (.int 0),
                                (v "defeatedConeAdmitErr").eq (.int 0),
                                (v "unpinnedAnchorErr").eq (.int 0),
                                (v "c4OrderErr").eq (.int 0),
                                (v "activeUmaUnits").eq (.int 0),
                                (v "stageCapUnits").eq (.int 0),
                                (v "allocatedGpuUnits").eq (v "freedGpuUnits"),
                                v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invUmaCapBounded",
            expr := (v "activeUmaUnits").le (v "maxUmaUnits") },
          { name := "invStageCapBounded",
            expr := (v "stageCapUnits").le (v "maxStageUnits") },
          { name := "invGpuConservation",
            expr := (v "allocatedGpuUnits").eq
                      (((v "activeUmaUnits").add (v "stageCapUnits")).add (v "freedGpuUnits")) },
          { name := "invSpeculativeGpuZero",
            expr := (v "speculativeGpuUnits").eq (.int 0) },
          { name := "invCachedConesBounded",
            expr := (v "cachedComposedCones").le (v "maxCachedCones") },
          { name := "invZeroFgDiskOnPoolHit",
            expr := (v "fgDiskReadUnitsOnHit").eq (.int 0) },
          { name := "invZeroRopePhaseError",
            expr := (v "ropePhaseErr").eq (.int 0) },
          { name := "invZeroGdnSpliceError",
            expr := (v "gdnSpliceErr").eq (.int 0) },
          { name := "invZeroDefeatedConeZombie",
            expr := (v "defeatedConeAdmitErr").eq (.int 0) },
          { name := "invZeroStaleOrForeignCone",
            expr := (v "staleOrForeignConeErr").eq (.int 0) },
          { name := "invZeroUnpinnedStratumAnchor",
            expr := (v "unpinnedAnchorErr").eq (.int 0) },
          { name := "invZeroNonCanonicalC4Order",
            expr := (v "c4OrderErr").eq (.int 0) } ],
      QntSpec.addActions
        [ { name := "composeColdConeAndMemoize",
            guards := [ (v "cachedComposedCones").lt (v "maxCachedCones") ],
            updates :=
              [ ("cachedComposedCones",     (v "cachedComposedCones").add (.int 1)),
                ("coldConeCompositions",    (v "coldConeCompositions").add (.int 1)),
                ("pinnedAnchorCoverageOps", (v "pinnedAnchorCoverageOps").add (.int 1)) ] },
          { name := "stitchSharedPrefixFirstStage",
            guards :=
              [ (v "cachedComposedCones").lt (v "maxCachedCones"),
                (v "stageCapUnits").eq (.int 0),
                (v "maxStageUnits").ge (.int 1) ],
            updates :=
              [ ("stageCapUnits",           .int 1),
                ("allocatedGpuUnits",       (v "allocatedGpuUnits").add (.int 1)),
                ("cachedComposedCones",     (v "cachedComposedCones").add (.int 1)),
                ("sharedPrefixStitches",    (v "sharedPrefixStitches").add (.int 1)),
                ("pinnedAnchorCoverageOps", (v "pinnedAnchorCoverageOps").add (.int 1)) ] },
          { name := "stitchSharedPrefixReuseStage",
            guards :=
              [ (v "cachedComposedCones").lt (v "maxCachedCones"),
                (v "stageCapUnits").ge (.int 1) ],
            updates :=
              [ ("cachedComposedCones",     (v "cachedComposedCones").add (.int 1)),
                ("sharedPrefixStitches",    (v "sharedPrefixStitches").add (.int 1)),
                ("pinnedAnchorCoverageOps", (v "pinnedAnchorCoverageOps").add (.int 1)) ] },
          { name := "mountExactComposedPoolHitReuseStage",
            guards :=
              [ (v "cachedComposedCones").ge (.int 1),
                (v "stageCapUnits").ge (.int 1) ],
            updates :=
              [ ("exactComposedHits",       (v "exactComposedHits").add (.int 1)),
                ("pinnedAnchorCoverageOps", (v "pinnedAnchorCoverageOps").add (.int 1)) ] },
          { name := "transitiveDefeatPurgeOneCone",
            guards := [ (v "cachedComposedCones").ge (.int 1) ],
            updates :=
              [ ("cachedComposedCones",    (v "cachedComposedCones").sub (.int 1)),
                ("transitiveDefeatPurges", (v "transitiveDefeatPurges").add (.int 1)) ] },
          { name := "bumpEpochFencePurgeAllCones",
            guards := [ (v "epochFencePurges").lt (.int 8) ],
            updates :=
              [ ("cachedComposedCones", .int 0),
                ("epochFencePurges",    (v "epochFencePurges").add (.int 1)) ] },
          { name := "releaseAllZeroLeak",
            guards := [],
            updates :=
              [ ("activeUmaUnits",      .int 0),
                ("stageCapUnits",       .int 0),
                ("freedGpuUnits",
                  ((v "freedGpuUnits").add (v "activeUmaUnits")).add (v "stageCapUnits")),
                ("cachedComposedCones", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "activeUmaUnits",          ty := .int, init := .int 0 },
          { name := "maxUmaUnits",             ty := .int, init := .int 2 },
          { name := "stageCapUnits",           ty := .int, init := .int 0 },
          { name := "maxStageUnits",           ty := .int, init := .int 1 },
          { name := "allocatedGpuUnits",       ty := .int, init := .int 0 },
          { name := "freedGpuUnits",           ty := .int, init := .int 0 },
          { name := "speculativeGpuUnits",     ty := .int, init := .int 0 },
          { name := "cachedComposedCones",     ty := .int, init := .int 0 },
          { name := "maxCachedCones",          ty := .int, init := .int 4 },
          { name := "exactComposedHits",       ty := .int, init := .int 0 },
          { name := "sharedPrefixStitches",    ty := .int, init := .int 0 },
          { name := "coldConeCompositions",    ty := .int, init := .int 0 },
          { name := "pinnedAnchorCoverageOps", ty := .int, init := .int 0 },
          { name := "transitiveDefeatPurges",  ty := .int, init := .int 0 },
          { name := "epochFencePurges",        ty := .int, init := .int 0 },
          { name := "fgDiskReadUnitsOnHit",    ty := .int, init := .int 0 },
          { name := "ropePhaseErr",            ty := .int, init := .int 0 },
          { name := "gdnSpliceErr",            ty := .int, init := .int 0 },
          { name := "defeatedConeAdmitErr",    ty := .int, init := .int 0 },
          { name := "staleOrForeignConeErr",   ty := .int, init := .int 0 },
          { name := "unpinnedAnchorErr",       ty := .int, init := .int 0 },
          { name := "c4OrderErr",              ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_multi_stratum_virtual_emmu_kv_composition_spec")

/-! ### 7 Kernel-Checked Oracle-Preserving Delta Mutants (`[RED-NEG-CS-1..7]`) -/

def neg1NaiveRopeBlindKvConcat : QntSpec :=
  positiveSpec.deriveMutant "neg1_naive_rope_blind_kv_concat_corrupts_phase"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugBlindKvConcatWithoutDeltaRopeEvolution",
          guards := [(v "ropePhaseErr").eq (.int 0)],
          updates := [("ropePhaseErr", .int 1)] } ]

def neg2RawGdnSpliceWithoutRecurrence : QntSpec :=
  positiveSpec.deriveMutant "neg2_gdn_state_splice_without_delta_recurrence"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugSpliceStandaloneGdnStateWithoutRecurrence",
          guards := [(v "gdnSpliceErr").eq (.int 0)],
          updates := [("gdnSpliceErr", .int 1)] } ]

def neg3DefeatedConstituentZombieCone : QntSpec :=
  positiveSpec.deriveMutant "neg3_defeated_constituent_stratum_zombie_cone"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAdmitComposedConeWithDefeatedConstituent",
          guards := [(v "defeatedConeAdmitErr").eq (.int 0)],
          updates := [("defeatedConeAdmitErr", .int 1)] } ]

def neg4StaleEpochOrForeignComposedCone : QntSpec :=
  positiveSpec.deriveMutant "neg4_stale_epoch_or_foreign_tenant_composed_cone"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAdmitStaleEpochOrForeignTenantComposedCone",
          guards := [(v "staleOrForeignConeErr").eq (.int 0)],
          updates := [("staleOrForeignConeErr", .int 1)] } ]

def neg5UnpinnedCrossStratumSuper32Anchor : QntSpec :=
  positiveSpec.deriveMutant "neg5_unpinned_cross_stratum_super32_anchor"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugSkipCrossStratumSuper32AnchorPinning",
          guards := [(v "unpinnedAnchorErr").eq (.int 0)],
          updates := [("unpinnedAnchorErr", .int 1)] } ]

def neg6NonCanonicalC4Permutation : QntSpec :=
  positiveSpec.deriveMutant "neg6_noncanonical_c4_permutation_ambiguity"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAdmitNonCanonicalC4StratumPermutation",
          guards := [(v "c4OrderErr").eq (.int 0)],
          updates := [("c4OrderErr", .int 1)] } ]

def neg7ComposedConeStageLeakOnTeardown : QntSpec :=
  positiveSpec.deriveMutant "neg7_composed_cone_gpu_or_stage_leak_on_teardown"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugReleaseComposedWorkspaceWithoutFreeingStage",
          guards := [(v "stageCapUnits").ge (.int 1)],
          updates := [("stageCapUnits", .int 0)] } ]

theorem neg1_preserves_oracle :
    neg1NaiveRopeBlindKvConcat.vars = positiveSpec.vars ∧
    neg1NaiveRopeBlindKvConcat.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2RawGdnSpliceWithoutRecurrence.vars = positiveSpec.vars ∧
    neg2RawGdnSpliceWithoutRecurrence.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3DefeatedConstituentZombieCone.vars = positiveSpec.vars ∧
    neg3DefeatedConstituentZombieCone.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4StaleEpochOrForeignComposedCone.vars = positiveSpec.vars ∧
    neg4StaleEpochOrForeignComposedCone.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5UnpinnedCrossStratumSuper32Anchor.vars = positiveSpec.vars ∧
    neg5UnpinnedCrossStratumSuper32Anchor.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6NonCanonicalC4Permutation.vars = positiveSpec.vars ∧
    neg6NonCanonicalC4Permutation.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7ComposedConeStageLeakOnTeardown.vars = positiveSpec.vars ∧
    neg7ComposedConeStageLeakOnTeardown.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_multi_stratum_virtual_emmu_kv_composition_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsMultiStratumVirtualEmmuKvCompositionSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1NaiveRopeBlindKvConcat,
      neg2RawGdnSpliceWithoutRecurrence,
      neg3DefeatedConstituentZombieCone,
      neg4StaleEpochOrForeignComposedCone,
      neg5UnpinnedCrossStratumSuper32Anchor,
      neg6NonCanonicalC4Permutation,
      neg7ComposedConeStageLeakOnTeardown ]
  deltaBase := some "ics_multi_stratum_virtual_emmu_kv_composition_base"

end Kontinuum.QuintProjection.IcsMultiStratumVirtualEmmuKvComposition
