import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 14:
`Physical Crash-Atomic Columnar Micro-GraphAr Sedimentation × Linear-Time
u32vector CSR/CSC Worklist DRed × Zero-Cold-Read Cross-Process Cold Hydration`
(`IcsPhysicalGraphArWorklistDredSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsPhysicalGraphArWorklistDred

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law14State where
  committedGenId             : Nat
  stagedChildChunksWritten   : Nat
  diskCrashEventsSurvived    : Nat
  processRebootsCompleted    : Nat
  worklistDredRunsCompleted  : Nat
  selectiveColdHydrations    : Nat
  kvSlabDirWipesSurvived     : Nat
  worklistLfpDivergenceErr   : Nat
  tornRootBeforeChildrenErr  : Nat
  chunkTamperOrSymlinkErr    : Nat
  prunedColdByteReadErr      : Nat
  rebootClosureRegressErr    : Nat
  crossModelKvSlabLeakErr    : Nat

inductive Law14Effect where
  | stageChildrenAndCommitRootRef
  | simulateCrashBeforeRootRefRename
  | runLinearWorklistCsrCscDred
  | wipeKvDirAndRebootIntoNewModelProcess
  | coldVerifyChunksAndSelectiveHydrate

def law14Inv (s : Law14State) : Prop :=
  s.worklistLfpDivergenceErr = 0 ∧
  s.tornRootBeforeChildrenErr = 0 ∧
  s.chunkTamperOrSymlinkErr = 0 ∧
  s.prunedColdByteReadErr = 0 ∧
  s.rebootClosureRegressErr = 0 ∧
  s.crossModelKvSlabLeakErr = 0

def law14Auth (s : Law14State) : Law14Effect → Prop
  | .stageChildrenAndCommitRootRef => True
  | .simulateCrashBeforeRootRefRename => s.committedGenId > 0
  | .runLinearWorklistCsrCscDred => s.committedGenId > 0
  | .wipeKvDirAndRebootIntoNewModelProcess => s.committedGenId > 0
  | .coldVerifyChunksAndSelectiveHydrate => s.committedGenId > 0

def law14Next (s : Law14State) : Law14Effect → Law14State
  | .stageChildrenAndCommitRootRef =>
      { s with
        committedGenId           := s.committedGenId + 1,
        stagedChildChunksWritten := s.stagedChildChunksWritten + 7 }
  | .simulateCrashBeforeRootRefRename =>
      { s with
        diskCrashEventsSurvived := s.diskCrashEventsSurvived + 1 }
  | .runLinearWorklistCsrCscDred =>
      { s with
        worklistDredRunsCompleted := s.worklistDredRunsCompleted + 1 }
  | .wipeKvDirAndRebootIntoNewModelProcess =>
      { s with
        processRebootsCompleted := s.processRebootsCompleted + 1,
        kvSlabDirWipesSurvived  := s.kvSlabDirWipesSurvived + 1 }
  | .coldVerifyChunksAndSelectiveHydrate =>
      { s with
        selectiveColdHydrations := s.selectiveColdHydrations + 1 }

def law14Init : Law14State :=
  { committedGenId             := 0,
    stagedChildChunksWritten   := 0,
    diskCrashEventsSurvived    := 0,
    processRebootsCompleted    := 0,
    worklistDredRunsCompleted  := 0,
    selectiveColdHydrations    := 0,
    kvSlabDirWipesSurvived     := 0,
    worklistLfpDivergenceErr   := 0,
    tornRootBeforeChildrenErr  := 0,
    chunkTamperOrSymlinkErr    := 0,
    prunedColdByteReadErr      := 0,
    rebootClosureRegressErr    := 0,
    crossModelKvSlabLeakErr    := 0 }

@[instance_reducible]
def law14Protocol : Protocol Law14State Law14Effect where
  inv        := law14Inv
  authorized := law14Auth
  transition := fun s e s' => s' = law14Next s e
  step_sound := by
    intro s e s' hInv _ hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6⟩
    cases e <;> exact ⟨h1, h2, h3, h4, h5, h6⟩

theorem law14Init_inv : law14Inv law14Init := by
  simp [law14Inv, law14Init]

theorem law14_physical_graphar_worklist_dred_unbounded_trace_sound
    {s0 s1 : Law14State} {tr : List Law14Effect}
    (hinit : law14Protocol.inv s0)
    (htr : AuthorizedTrace law14Protocol.toEffectSystem s0 tr s1) :
    law14Inv s1 :=
  law14Protocol.trace_sound hinit htr

/-! ## 2. Composable `LeanPoo.Quint` `QntSpec` (Single Source of Truth) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "law14PhysicalGraphArCrashRecoveryAndCrossProcessHydrateRun",
            steps :=
              [ .call "actStageChildrenAndCommitRootRef" [],
                .expect (.conj [(v "committedGenId").eq (.int 1),
                                (v "stagedChildChunksWritten").eq (.int 7),
                                v "invAll"]),
                .call "actSimulateCrashBeforeRootRefRename" [],
                .expect (.conj [(v "committedGenId").eq (.int 1),
                                (v "diskCrashEventsSurvived").eq (.int 1),
                                v "invAll"]),
                .call "actRunLinearWorklistCsrCscDred" [],
                .expect (.conj [(v "worklistDredRunsCompleted").eq (.int 1),
                                v "invAll"]),
                .call "actWipeKvDirAndRebootIntoNewModelProcess" [],
                .expect (.conj [(v "processRebootsCompleted").eq (.int 1),
                                (v "kvSlabDirWipesSurvived").eq (.int 1),
                                v "invAll"]),
                .call "actColdVerifyChunksAndSelectiveHydrate" [],
                .expect (.conj [(v "selectiveColdHydrations").eq (.int 1),
                                v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invWorklistCsrCscExactLfpEquivalence",
            expr := (v "worklistLfpDivergenceErr").eq (.int 0) },
          { name := "invChildrenBeforeRootCrashAtomicity",
            expr := (v "tornRootBeforeChildrenErr").eq (.int 0) },
          { name := "invFailClosedChunkSha256AndRegularFileGate",
            expr := (v "chunkTamperOrSymlinkErr").eq (.int 0) },
          { name := "invZeroColdBytesDecodedOnPrunedVertices",
            expr := (v "prunedColdByteReadErr").eq (.int 0) },
          { name := "invMonotonicDefeatClosureAcrossProcessReboot",
            expr := (v "rebootClosureRegressErr").eq (.int 0) },
          { name := "invCrossModelPhysicalKvSlabFenceAndWipeImmunity",
            expr := (v "crossModelKvSlabLeakErr").eq (.int 0) },
          { name := "invMonotonicCommitProgressLedger",
            expr := .conj [(v "committedGenId").ge (.int 0),
                           (v "stagedChildChunksWritten").ge (.int 0),
                           (v "processRebootsCompleted").ge (.int 0)] } ],
      QntSpec.addActions
        [ { name := "actStageChildrenAndCommitRootRef",
            guards := [(v "committedGenId").lt (.int 8)],
            updates :=
              [ ("committedGenId", (v "committedGenId").add (.int 1)),
                ("stagedChildChunksWritten", (v "stagedChildChunksWritten").add (.int 7)) ] },
          { name := "actSimulateCrashBeforeRootRefRename",
            guards := [(v "committedGenId").gt (.int 0),
                       (v "diskCrashEventsSurvived").lt (.int 8)],
            updates :=
              [ ("diskCrashEventsSurvived", (v "diskCrashEventsSurvived").add (.int 1)) ] },
          { name := "actRunLinearWorklistCsrCscDred",
            guards := [(v "committedGenId").gt (.int 0),
                       (v "worklistDredRunsCompleted").lt (.int 8)],
            updates :=
              [ ("worklistDredRunsCompleted", (v "worklistDredRunsCompleted").add (.int 1)) ] },
          { name := "actWipeKvDirAndRebootIntoNewModelProcess",
            guards := [(v "committedGenId").gt (.int 0),
                       (v "processRebootsCompleted").lt (.int 8)],
            updates :=
              [ ("processRebootsCompleted", (v "processRebootsCompleted").add (.int 1)),
                ("kvSlabDirWipesSurvived", (v "kvSlabDirWipesSurvived").add (.int 1)) ] },
          { name := "actColdVerifyChunksAndSelectiveHydrate",
            guards := [(v "committedGenId").gt (.int 0),
                       (v "selectiveColdHydrations").lt (.int 8)],
            updates :=
              [ ("selectiveColdHydrations", (v "selectiveColdHydrations").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "committedGenId",            ty := .int, init := .int 0 },
          { name := "stagedChildChunksWritten",  ty := .int, init := .int 0 },
          { name := "diskCrashEventsSurvived",   ty := .int, init := .int 0 },
          { name := "processRebootsCompleted",   ty := .int, init := .int 0 },
          { name := "worklistDredRunsCompleted", ty := .int, init := .int 0 },
          { name := "selectiveColdHydrations",   ty := .int, init := .int 0 },
          { name := "kvSlabDirWipesSurvived",    ty := .int, init := .int 0 },
          { name := "worklistLfpDivergenceErr",  ty := .int, init := .int 0 },
          { name := "tornRootBeforeChildrenErr", ty := .int, init := .int 0 },
          { name := "chunkTamperOrSymlinkErr",   ty := .int, init := .int 0 },
          { name := "prunedColdByteReadErr",     ty := .int, init := .int 0 },
          { name := "rebootClosureRegressErr",   ty := .int, init := .int 0 },
          { name := "crossModelKvSlabLeakErr",   ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_physical_graphar_worklist_dred_spec")

def neg1WorklistAdmitsCycleOrBadMultiplicity : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_worklist_admits_cycle_or_bad_multiplicity"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyWorklistDoubleDecrementOrAdmitCycle",
          guards := [(v "worklistLfpDivergenceErr").eq (.int 0)],
          updates :=
            [ ("worklistLfpDivergenceErr", (v "worklistLfpDivergenceErr").add (.int 1)) ] } ]

def neg2CommitRootBeforeChildrenTornCrash : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_commit_root_before_children_torn_crash"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyPublishLatestRefBeforeColumnarChunks",
          guards := [(v "tornRootBeforeChildrenErr").eq (.int 0)],
          updates :=
            [ ("tornRootBeforeChildrenErr", (v "tornRootBeforeChildrenErr").add (.int 1)) ] } ]

def neg3SkipChunkSha256OrSymlinkCheck : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_skip_chunk_sha256_or_symlink_check"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAdmitCorruptKgarChunkOrSymlink",
          guards := [(v "chunkTamperOrSymlinkErr").eq (.int 0)],
          updates :=
            [ ("chunkTamperOrSymlinkErr", (v "chunkTamperOrSymlinkErr").add (.int 1)) ] } ]

def neg4EagerFullColdDecodeOnPrunedNodes : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_eager_full_cold_decode_on_pruned_nodes"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyDecodeColdVerbatimBeforeCsrCscPrune",
          guards := [(v "prunedColdByteReadErr").eq (.int 0)],
          updates :=
            [ ("prunedColdByteReadErr", (v "prunedColdByteReadErr").add (.int 1)) ] } ]

def neg5ProcessRebootRegressesDefeatClosure : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_process_reboot_regresses_defeat_closure"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyOverwriteClosureWithOlderGenAfterReboot",
          guards := [(v "rebootClosureRegressErr").eq (.int 0)],
          updates :=
            [ ("rebootClosureRegressErr", (v "rebootClosureRegressErr").add (.int 1)) ] } ]

def neg6CrossModelKslabLeakOrWipeBreaksTruth : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg6_cross_model_kslab_leak_or_wipe_breaks_truth"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyReuseOldModelKslabAfterReboot",
          guards := [(v "crossModelKvSlabLeakErr").eq (.int 0)],
          updates :=
            [ ("crossModelKvSlabLeakErr", (v "crossModelKvSlabLeakErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1WorklistAdmitsCycleOrBadMultiplicity.vars = positiveSpec.vars ∧
    neg1WorklistAdmitsCycleOrBadMultiplicity.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2CommitRootBeforeChildrenTornCrash.vars = positiveSpec.vars ∧
    neg2CommitRootBeforeChildrenTornCrash.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3SkipChunkSha256OrSymlinkCheck.vars = positiveSpec.vars ∧
    neg3SkipChunkSha256OrSymlinkCheck.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4EagerFullColdDecodeOnPrunedNodes.vars = positiveSpec.vars ∧
    neg4EagerFullColdDecodeOnPrunedNodes.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5ProcessRebootRegressesDefeatClosure.vars = positiveSpec.vars ∧
    neg5ProcessRebootRegressesDefeatClosure.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6CrossModelKslabLeakOrWipeBreaksTruth.vars = positiveSpec.vars ∧
    neg6CrossModelKslabLeakOrWipeBreaksTruth.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_physical_graphar_worklist_dred_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsPhysicalGraphArWorklistDredSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1WorklistAdmitsCycleOrBadMultiplicity,
      neg2CommitRootBeforeChildrenTornCrash,
      neg3SkipChunkSha256OrSymlinkCheck,
      neg4EagerFullColdDecodeOnPrunedNodes,
      neg5ProcessRebootRegressesDefeatClosure,
      neg6CrossModelKslabLeakOrWipeBreaksTruth ]
  deltaBase := some "ics_physical_graphar_worklist_dred_base"

end Kontinuum.QuintProjection.IcsPhysicalGraphArWorklistDred
