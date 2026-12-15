import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 18:
`O(|Delta|) Incremental Append-Only KONTGAR1 Delta-Chunk Sedimentation,
Inter-Wave GPU Holographic MoE Expert Transfer (Wave w -> Wave w+1 Plane-0
Migration) & Endogenous Anti-Chatter Cross-Turn Experience Auto-Sedimentation`
(`IcsDeltaChunkInterWaveHoloSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsDeltaChunkInterWaveHolo

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law18State where
  deltaChainDepth             : Nat
  multiChunkHydrations        : Nat
  interWaveHoloTransfers      : Nat
  endogenousAutoCommits       : Nat
  historicalRewriteErr        : Nat
  brokenParentCidErr          : Nat
  crossChunkZombieErr         : Nat
  crossTenantInterWaveBleedErr : Nat
  spineOrRecompileErr         : Nat
  chatterCommittedErr         : Nat

inductive Law18Effect where
  | appendDeltaChunkCommit
  | hydrateMultiChunkSelective
  | transferInterWaveHologramPlane0
  | commitEndogenousVerifiedExperience

def law18Inv (s : Law18State) : Prop :=
  s.historicalRewriteErr = 0 ∧
  s.brokenParentCidErr = 0 ∧
  s.crossChunkZombieErr = 0 ∧
  s.crossTenantInterWaveBleedErr = 0 ∧
  s.spineOrRecompileErr = 0 ∧
  s.chatterCommittedErr = 0

def law18Auth (s : Law18State) : Law18Effect → Prop
  | .appendDeltaChunkCommit => True
  | .hydrateMultiChunkSelective => s.deltaChainDepth > 0
  | .transferInterWaveHologramPlane0 => s.multiChunkHydrations > 0
  | .commitEndogenousVerifiedExperience => s.multiChunkHydrations > 0

def law18Step (s : Law18State) : Law18Effect → Law18State
  | .appendDeltaChunkCommit =>
      { s with deltaChainDepth := s.deltaChainDepth + 1 }
  | .hydrateMultiChunkSelective =>
      { s with multiChunkHydrations := s.multiChunkHydrations + 1 }
  | .transferInterWaveHologramPlane0 =>
      { s with interWaveHoloTransfers := s.interWaveHoloTransfers + 1 }
  | .commitEndogenousVerifiedExperience =>
      { s with endogenousAutoCommits := s.endogenousAutoCommits + 1,
               deltaChainDepth := s.deltaChainDepth + 1 }

def law18Init : Law18State :=
  { deltaChainDepth := 0, multiChunkHydrations := 0,
    interWaveHoloTransfers := 0, endogenousAutoCommits := 0,
    historicalRewriteErr := 0, brokenParentCidErr := 0,
    crossChunkZombieErr := 0, crossTenantInterWaveBleedErr := 0,
    spineOrRecompileErr := 0, chatterCommittedErr := 0 }

@[instance_reducible]
def law18Protocol : Protocol Law18State Law18Effect where
  inv        := law18Inv
  authorized := law18Auth
  transition := fun s e s' => s' = law18Step s e
  step_sound := by
    intro s e s' hInv _ hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6⟩
    cases e <;> exact ⟨h1, h2, h3, h4, h5, h6⟩

theorem law18Init_inv : law18Inv law18Init := by
  simp [law18Inv, law18Init]

theorem law18_trace_soundness
    {s0 s1 : Law18State} {tr : List Law18Effect}
    (hinit : law18Protocol.inv s0)
    (htr : AuthorizedTrace law18Protocol.toEffectSystem s0 tr s1) :
    law18Inv s1 :=
  law18Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Positive Spec & 6 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "positiveDeltaChunkInterWaveHoloTest",
            steps :=
              [ .call "actAppendDeltaChunkCommit" [],
                .expect (.conj [(v "deltaChainDepth").eq (.int 1),
                                v "invAll"]),
                .call "actHydrateMultiChunkSelective" [],
                .expect (.conj [(v "multiChunkHydrations").eq (.int 1),
                                v "invAll"]),
                .call "actTransferInterWaveHologramPlane0" [],
                .expect (.conj [(v "interWaveHoloTransfers").eq (.int 1),
                                v "invAll"]),
                .call "actCommitEndogenousVerifiedExperience" [],
                .expect (.conj [(v "endogenousAutoCommits").eq (.int 1),
                                (v "deltaChainDepth").eq (.int 2),
                                v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invLaw18ZeroHistoricalBaseRewrite",
            expr := (v "historicalRewriteErr").eq (.int 0) },
          { name := "invLaw18ZeroBrokenParentCidLink",
            expr := (v "brokenParentCidErr").eq (.int 0) },
          { name := "invLaw18ZeroCrossChunkZombie",
            expr := (v "crossChunkZombieErr").eq (.int 0) },
          { name := "invLaw18ZeroCrossTenantInterWaveBleed",
            expr := (v "crossTenantInterWaveBleedErr").eq (.int 0) },
          { name := "invLaw18ZeroSpineCorruptOrTapeRecompile",
            expr := (v "spineOrRecompileErr").eq (.int 0) },
          { name := "invLaw18ZeroChatterCommittedToDelta",
            expr := (v "chatterCommittedErr").eq (.int 0) },
          { name := "invLaw18DeltaInterWaveProgressBounds",
            expr := .conj [(v "deltaChainDepth").ge (.int 0),
                           (v "multiChunkHydrations").ge (.int 0),
                           (v "interWaveHoloTransfers").ge (.int 0),
                           (v "endogenousAutoCommits").ge (.int 0)] } ],
      QntSpec.addActions
        [ { name := "actAppendDeltaChunkCommit",
            guards := [(v "deltaChainDepth").lt (.int 16)],
            updates :=
              [ ("deltaChainDepth", (v "deltaChainDepth").add (.int 1)) ] },
          { name := "actHydrateMultiChunkSelective",
            guards := [(v "deltaChainDepth").gt (.int 0),
                       (v "multiChunkHydrations").lt (.int 16)],
            updates :=
              [ ("multiChunkHydrations", (v "multiChunkHydrations").add (.int 1)) ] },
          { name := "actTransferInterWaveHologramPlane0",
            guards := [(v "multiChunkHydrations").gt (.int 0),
                       (v "interWaveHoloTransfers").lt (.int 16)],
            updates :=
              [ ("interWaveHoloTransfers", (v "interWaveHoloTransfers").add (.int 1)) ] },
          { name := "actCommitEndogenousVerifiedExperience",
            guards := [(v "multiChunkHydrations").gt (.int 0),
                       (v "endogenousAutoCommits").lt (.int 8),
                       (v "deltaChainDepth").lt (.int 16)],
            updates :=
              [ ("endogenousAutoCommits", (v "endogenousAutoCommits").add (.int 1)),
                ("deltaChainDepth", (v "deltaChainDepth").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "deltaChainDepth",              ty := .int, init := .int 0 },
          { name := "multiChunkHydrations",         ty := .int, init := .int 0 },
          { name := "interWaveHoloTransfers",       ty := .int, init := .int 0 },
          { name := "endogenousAutoCommits",        ty := .int, init := .int 0 },
          { name := "historicalRewriteErr",         ty := .int, init := .int 0 },
          { name := "brokenParentCidErr",           ty := .int, init := .int 0 },
          { name := "crossChunkZombieErr",          ty := .int, init := .int 0 },
          { name := "crossTenantInterWaveBleedErr", ty := .int, init := .int 0 },
          { name := "spineOrRecompileErr",          ty := .int, init := .int 0 },
          { name := "chatterCommittedErr",          ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_delta_chunk_interwave_holo_spec")

def neg1HistoricalBaseRewrite : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_historical_base_chunk_rewritten_on_delta"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyRewriteHistoricalBaseChunkDuringDeltaCommit",
          guards := [(v "historicalRewriteErr").eq (.int 0)],
          updates :=
            [ ("historicalRewriteErr", (v "historicalRewriteErr").add (.int 1)) ] } ]

def neg2BrokenParentCid : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_broken_parent_cid_chain_admitted"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAdmitDeltaChunkWithBrokenParentCid",
          guards := [(v "brokenParentCidErr").eq (.int 0)],
          updates :=
            [ ("brokenParentCidErr", (v "brokenParentCidErr").add (.int 1)) ] } ]

def neg3CrossChunkZombie : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_cross_chunk_defeated_zombie_revived"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyReviveBaseEntityDefeatedByDeltaChunk",
          guards := [(v "crossChunkZombieErr").eq (.int 0)],
          updates :=
            [ ("crossChunkZombieErr", (v "crossChunkZombieErr").add (.int 1)) ] } ]

def neg4CrossTenantInterWaveBleed : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_cross_tenant_interwave_hologram_bleed"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyPromoteForeignTenantHologramBetweenWaves",
          guards := [(v "crossTenantInterWaveBleedErr").eq (.int 0)],
          updates :=
            [ ("crossTenantInterWaveBleedErr", (v "crossTenantInterWaveBleedErr").add (.int 1)) ] } ]

def neg5SpineOrRecompile : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_interwave_spine_corrupt_or_tape_recompile"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyCorruptSpineOrRecompileTapeOnInterWaveTransfer",
          guards := [(v "spineOrRecompileErr").eq (.int 0)],
          updates :=
            [ ("spineOrRecompileErr", (v "spineOrRecompileErr").add (.int 1)) ] } ]

def neg6ChatterCommitted : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg6_chatter_admitted_into_delta_sediment"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyCommitUnverifiedChatterIntoDeltaChunk",
          guards := [(v "chatterCommittedErr").eq (.int 0)],
          updates :=
            [ ("chatterCommittedErr", (v "chatterCommittedErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1HistoricalBaseRewrite.vars = positiveSpec.vars ∧
    neg1HistoricalBaseRewrite.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2BrokenParentCid.vars = positiveSpec.vars ∧
    neg2BrokenParentCid.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3CrossChunkZombie.vars = positiveSpec.vars ∧
    neg3CrossChunkZombie.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4CrossTenantInterWaveBleed.vars = positiveSpec.vars ∧
    neg4CrossTenantInterWaveBleed.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5SpineOrRecompile.vars = positiveSpec.vars ∧
    neg5SpineOrRecompile.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6ChatterCommitted.vars = positiveSpec.vars ∧
    neg6ChatterCommitted.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_delta_chunk_interwave_holo_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsDeltaChunkInterWaveHoloSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1HistoricalBaseRewrite,
      neg2BrokenParentCid,
      neg3CrossChunkZombie,
      neg4CrossTenantInterWaveBleed,
      neg5SpineOrRecompile,
      neg6ChatterCommitted ]
  deltaBase := some "ics_delta_chunk_interwave_holo_base"

end Kontinuum.QuintProjection.IcsDeltaChunkInterWaveHolo
