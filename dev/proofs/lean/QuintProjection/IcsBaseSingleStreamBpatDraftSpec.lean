import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 15:
`Zero-Drift Base K=1 Single-Stream BPAT Collapse: Expert-Parallel 0-ULP Runway x
Defeat-Fenced Epistemic Context Multi-Branch Admission & Cross-Model Trajectory Fence`
(`IcsBaseSingleStreamBpatDraftSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsBaseSingleStreamBpatDraft

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law15State where
  runwayWavesCompleted       : Nat
  epistemicTreeWavesAdmitted : Nat
  verifiedTokensCommitted    : Nat
  prunerContextSeedsApplied  : Nat
  maxwellFallbacksTriggered  : Nat
  nonCanonicalReduceErr      : Nat
  sramOrAliasFusionErr       : Nat
  zombieOrForeignDraftErr    : Nat
  treeCapOrDupSiblingErr     : Nat
  unverifiedKvSpliceErr      : Nat
  crossModelTrajLeakErr      : Nat

inductive Law15Effect where
  | executeExpertParallelB1Runway
  | indexDefeatFencedCausalCutDrafts
  | admitAndVerifyEpistemicDraftWave
  | throttleMaxwellDemonToB1Runway
  | switchModelFenceRejectForeignTraj

def law15Inv (s : Law15State) : Prop :=
  s.nonCanonicalReduceErr = 0 ∧
  s.sramOrAliasFusionErr = 0 ∧
  s.zombieOrForeignDraftErr = 0 ∧
  s.treeCapOrDupSiblingErr = 0 ∧
  s.unverifiedKvSpliceErr = 0 ∧
  s.crossModelTrajLeakErr = 0

def law15Auth (s : Law15State) : Law15Effect → Prop
  | .executeExpertParallelB1Runway => True
  | .indexDefeatFencedCausalCutDrafts => True
  | .admitAndVerifyEpistemicDraftWave => s.prunerContextSeedsApplied > 0
  | .throttleMaxwellDemonToB1Runway => s.runwayWavesCompleted > 0
  | .switchModelFenceRejectForeignTraj => s.verifiedTokensCommitted > 0

def law15Next (s : Law15State) : Law15Effect → Law15State
  | .executeExpertParallelB1Runway =>
      { s with
        runwayWavesCompleted    := s.runwayWavesCompleted + 1,
        verifiedTokensCommitted := s.verifiedTokensCommitted + 1 }
  | .indexDefeatFencedCausalCutDrafts =>
      { s with
        prunerContextSeedsApplied := s.prunerContextSeedsApplied + 1 }
  | .admitAndVerifyEpistemicDraftWave =>
      { s with
        epistemicTreeWavesAdmitted := s.epistemicTreeWavesAdmitted + 1,
        verifiedTokensCommitted    := s.verifiedTokensCommitted + 4 }
  | .throttleMaxwellDemonToB1Runway =>
      { s with
        maxwellFallbacksTriggered := s.maxwellFallbacksTriggered + 1,
        runwayWavesCompleted      := s.runwayWavesCompleted + 1,
        verifiedTokensCommitted   := s.verifiedTokensCommitted + 1 }
  | .switchModelFenceRejectForeignTraj =>
      { s with
        runwayWavesCompleted := s.runwayWavesCompleted + 1 }

def law15Init : Law15State :=
  { runwayWavesCompleted       := 0,
    epistemicTreeWavesAdmitted := 0,
    verifiedTokensCommitted    := 0,
    prunerContextSeedsApplied  := 0,
    maxwellFallbacksTriggered  := 0,
    nonCanonicalReduceErr      := 0,
    sramOrAliasFusionErr       := 0,
    zombieOrForeignDraftErr    := 0,
    treeCapOrDupSiblingErr     := 0,
    unverifiedKvSpliceErr      := 0,
    crossModelTrajLeakErr      := 0 }

@[instance_reducible]
def law15Protocol : Protocol Law15State Law15Effect where
  inv        := law15Inv
  authorized := law15Auth
  transition := fun s e s' => s' = law15Next s e
  step_sound := by
    intro s e s' hInv _ hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6⟩
    cases e <;> exact ⟨h1, h2, h3, h4, h5, h6⟩

theorem law15Init_inv : law15Inv law15Init := by
  simp [law15Inv, law15Init]

theorem law15_base_k1_bpat_unbounded_trace_sound
    {s0 s1 : Law15State} {tr : List Law15Effect}
    (hinit : law15Protocol.inv s0)
    (htr : AuthorizedTrace law15Protocol.toEffectSystem s0 tr s1) :
    law15Inv s1 :=
  law15Protocol.trace_sound hinit htr

/-! ## 2. Composable `LeanPoo.Quint` `QntSpec` (Single Source of Truth) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "law15BaseK1RunwayAndEpistemicDraftRun",
            steps :=
              [ .call "actIndexDefeatFencedCausalCutDrafts" [],
                .expect (.conj [(v "prunerContextSeedsApplied").eq (.int 1),
                                v "invAll"]),
                .call "actExecuteExpertParallelB1Runway" [],
                .expect (.conj [(v "runwayWavesCompleted").eq (.int 1),
                                (v "verifiedTokensCommitted").eq (.int 1),
                                v "invAll"]),
                .call "actAdmitAndVerifyEpistemicDraftWave" [],
                .expect (.conj [(v "epistemicTreeWavesAdmitted").eq (.int 1),
                                (v "verifiedTokensCommitted").eq (.int 5),
                                v "invAll"]),
                .call "actThrottleMaxwellDemonToB1Runway" [],
                .expect (.conj [(v "maxwellFallbacksTriggered").eq (.int 1),
                                (v "verifiedTokensCommitted").eq (.int 6),
                                v "invAll"]),
                .call "actSwitchModelFenceRejectForeignTraj" [],
                .expect (.conj [(v "runwayWavesCompleted").eq (.int 3),
                                v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invCanonicalOrderedExpertReduceZeroUlp",
            expr := (v "nonCanonicalReduceErr").eq (.int 0) },
          { name := "invSramAndDeadScratchRmsNormGluFusion",
            expr := (v "sramOrAliasFusionErr").eq (.int 0) },
          { name := "invDefeatFencedZeroZombieOrForeignDrafts",
            expr := (v "zombieOrForeignDraftErr").eq (.int 0) },
          { name := "invZeroBlitTreeCapAndNoDupSibling",
            expr := (v "treeCapOrDupSiblingErr").eq (.int 0) },
          { name := "invZeroUnverifiedKvSplices",
            expr := (v "unverifiedKvSpliceErr").eq (.int 0) },
          { name := "invCrossModelTrajectoryFingerprintFence",
            expr := (v "crossModelTrajLeakErr").eq (.int 0) },
          { name := "invMonotonicBpatCommitProgress",
            expr := .conj [(v "runwayWavesCompleted").ge (.int 0),
                           (v "epistemicTreeWavesAdmitted").ge (.int 0),
                           (v "verifiedTokensCommitted").ge (.int 0)] } ],
      QntSpec.addActions
        [ { name := "actExecuteExpertParallelB1Runway",
            guards := [(v "runwayWavesCompleted").lt (.int 8)],
            updates :=
              [ ("runwayWavesCompleted", (v "runwayWavesCompleted").add (.int 1)),
                ("verifiedTokensCommitted", (v "verifiedTokensCommitted").add (.int 1)) ] },
          { name := "actIndexDefeatFencedCausalCutDrafts",
            guards := [(v "prunerContextSeedsApplied").lt (.int 8)],
            updates :=
              [ ("prunerContextSeedsApplied", (v "prunerContextSeedsApplied").add (.int 1)) ] },
          { name := "actAdmitAndVerifyEpistemicDraftWave",
            guards := [(v "prunerContextSeedsApplied").gt (.int 0),
                       (v "epistemicTreeWavesAdmitted").lt (.int 8)],
            updates :=
              [ ("epistemicTreeWavesAdmitted", (v "epistemicTreeWavesAdmitted").add (.int 1)),
                ("verifiedTokensCommitted", (v "verifiedTokensCommitted").add (.int 4)) ] },
          { name := "actThrottleMaxwellDemonToB1Runway",
            guards := [(v "runwayWavesCompleted").gt (.int 0),
                       (v "maxwellFallbacksTriggered").lt (.int 8)],
            updates :=
              [ ("maxwellFallbacksTriggered", (v "maxwellFallbacksTriggered").add (.int 1)),
                ("runwayWavesCompleted", (v "runwayWavesCompleted").add (.int 1)),
                ("verifiedTokensCommitted", (v "verifiedTokensCommitted").add (.int 1)) ] },
          { name := "actSwitchModelFenceRejectForeignTraj",
            guards := [(v "verifiedTokensCommitted").gt (.int 0),
                       (v "runwayWavesCompleted").lt (.int 8)],
            updates :=
              [ ("runwayWavesCompleted", (v "runwayWavesCompleted").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "runwayWavesCompleted",       ty := .int, init := .int 0 },
          { name := "epistemicTreeWavesAdmitted", ty := .int, init := .int 0 },
          { name := "verifiedTokensCommitted",    ty := .int, init := .int 0 },
          { name := "prunerContextSeedsApplied",  ty := .int, init := .int 0 },
          { name := "maxwellFallbacksTriggered",  ty := .int, init := .int 0 },
          { name := "nonCanonicalReduceErr",      ty := .int, init := .int 0 },
          { name := "sramOrAliasFusionErr",       ty := .int, init := .int 0 },
          { name := "zombieOrForeignDraftErr",    ty := .int, init := .int 0 },
          { name := "treeCapOrDupSiblingErr",     ty := .int, init := .int 0 },
          { name := "unverifiedKvSpliceErr",      ty := .int, init := .int 0 },
          { name := "crossModelTrajLeakErr",      ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_base_single_stream_bpat_draft_spec")

def neg1NonCanonicalReduce : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_non_canonical_moe_warp_reduce"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyReverseWarpReduceOrder",
          guards := [(v "nonCanonicalReduceErr").eq (.int 0)],
          updates :=
            [ ("nonCanonicalReduceErr", (v "nonCanonicalReduceErr").add (.int 1)) ] } ]

def neg2SramOrAliasFusion : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_sram_overflow_or_live_xnorm_alias"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyFuseOversizedOrLiveXnormGlu",
          guards := [(v "sramOrAliasFusionErr").eq (.int 0)],
          updates :=
            [ ("sramOrAliasFusionErr", (v "sramOrAliasFusionErr").add (.int 1)) ] } ]

def neg3ZombieOrForeignDraft : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_index_defeated_or_foreign_node_draft"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyIndexZombieOrForeignTenantIntoDrafter",
          guards := [(v "zombieOrForeignDraftErr").eq (.int 0)],
          updates :=
            [ ("zombieOrForeignDraftErr", (v "zombieOrForeignDraftErr").add (.int 1)) ] } ]

def neg4TreeCapOrDupSibling : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_exceed_hwcap_or_dup_sibling"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyEmitOversizedOrDuplicateSiblingTree",
          guards := [(v "treeCapOrDupSiblingErr").eq (.int 0)],
          updates :=
            [ ("treeCapOrDupSiblingErr", (v "treeCapOrDupSiblingErr").add (.int 1)) ] } ]

def neg5UnverifiedKvSplice : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_splice_unverified_draft_into_kv"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggySpliceUnverifiedContextTokensToEmmuKv",
          guards := [(v "unverifiedKvSpliceErr").eq (.int 0)],
          updates :=
            [ ("unverifiedKvSpliceErr", (v "unverifiedKvSpliceErr").add (.int 1)) ] } ]

def neg6CrossModelTrajLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg6_replay_foreign_model_traj_ids"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAdmitForeignTokenizerTrajCartridge",
          guards := [(v "crossModelTrajLeakErr").eq (.int 0)],
          updates :=
            [ ("crossModelTrajLeakErr", (v "crossModelTrajLeakErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1NonCanonicalReduce.vars = positiveSpec.vars ∧
    neg1NonCanonicalReduce.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2SramOrAliasFusion.vars = positiveSpec.vars ∧
    neg2SramOrAliasFusion.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3ZombieOrForeignDraft.vars = positiveSpec.vars ∧
    neg3ZombieOrForeignDraft.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4TreeCapOrDupSibling.vars = positiveSpec.vars ∧
    neg4TreeCapOrDupSibling.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5UnverifiedKvSplice.vars = positiveSpec.vars ∧
    neg5UnverifiedKvSplice.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6CrossModelTrajLeak.vars = positiveSpec.vars ∧
    neg6CrossModelTrajLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_base_single_stream_bpat_draft_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsBaseSingleStreamBpatDraftSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1NonCanonicalReduce,
      neg2SramOrAliasFusion,
      neg3ZombieOrForeignDraft,
      neg4TreeCapOrDupSibling,
      neg5UnverifiedKvSplice,
      neg6CrossModelTrajLeak ]
  deltaBase := some "ics_base_single_stream_bpat_draft_base"

end Kontinuum.QuintProjection.IcsBaseSingleStreamBpatDraft
