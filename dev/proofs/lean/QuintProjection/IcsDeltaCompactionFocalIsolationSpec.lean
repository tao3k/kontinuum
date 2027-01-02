import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 19:
`Crash-Atomic Non-Mutating KONTGAR1 Delta-Chain Compaction (O(K) -> O(1))
& Non-Interfering Query-Scoped Causal Focal Isolation (Super32 Anchor Isolation)`
(`IcsDeltaCompactionFocalIsolationSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsDeltaCompactionFocalIsolation

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law19State where
  deltaChainDepth           : Nat
  compactionCount           : Nat
  focalIsolatedQueries      : Nat
  super32FocalMasksApplied  : Nat
  baseRewriteErr            : Nat
  zombieOrLossErr           : Nat
  unorderedRefOrParentErr   : Nat
  siblingBleedOrPromptErr   : Nat
  destructiveSiblingErr     : Nat
  spineOrFocalMaskOverlapErr : Nat

inductive Law19Effect where
  | appendDeltaChunk
  | compactDeltaChainToOne
  | executeFocalIsolatedQuery
  | applySuper32FocalMask

def law19Inv (s : Law19State) : Prop :=
  s.baseRewriteErr = 0 ∧
  s.zombieOrLossErr = 0 ∧
  s.unorderedRefOrParentErr = 0 ∧
  s.siblingBleedOrPromptErr = 0 ∧
  s.destructiveSiblingErr = 0 ∧
  s.spineOrFocalMaskOverlapErr = 0

def law19Auth (s : Law19State) : Law19Effect → Prop
  | .appendDeltaChunk => True
  | .compactDeltaChainToOne => s.deltaChainDepth ≥ 2
  | .executeFocalIsolatedQuery => s.deltaChainDepth ≥ 1
  | .applySuper32FocalMask => s.focalIsolatedQueries ≥ 1

def law19Step (s : Law19State) : Law19Effect → Law19State
  | .appendDeltaChunk =>
      { s with deltaChainDepth := s.deltaChainDepth + 1 }
  | .compactDeltaChainToOne =>
      { s with deltaChainDepth := 1,
               compactionCount := s.compactionCount + 1 }
  | .executeFocalIsolatedQuery =>
      { s with focalIsolatedQueries := s.focalIsolatedQueries + 1 }
  | .applySuper32FocalMask =>
      { s with super32FocalMasksApplied := s.super32FocalMasksApplied + 1 }

def law19Init : Law19State :=
  { deltaChainDepth := 0, compactionCount := 0,
    focalIsolatedQueries := 0, super32FocalMasksApplied := 0,
    baseRewriteErr := 0, zombieOrLossErr := 0,
    unorderedRefOrParentErr := 0, siblingBleedOrPromptErr := 0,
    destructiveSiblingErr := 0, spineOrFocalMaskOverlapErr := 0 }

@[instance_reducible]
def law19Protocol : Protocol Law19State Law19Effect where
  inv        := law19Inv
  authorized := law19Auth
  transition := fun s e s' => s' = law19Step s e
  step_sound := by
    intro s e s' hInv _ hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6⟩
    cases e <;> exact ⟨h1, h2, h3, h4, h5, h6⟩

theorem law19Init_inv : law19Inv law19Init := by
  simp [law19Inv, law19Init]

theorem law19_trace_soundness
    {s0 s1 : Law19State} {tr : List Law19Effect}
    (hinit : law19Protocol.inv s0)
    (htr : AuthorizedTrace law19Protocol.toEffectSystem s0 tr s1) :
    law19Inv s1 :=
  law19Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Positive Spec & 6 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "positiveDeltaCompactionFocalIsolationTest",
            steps :=
              [ .call "actAppendDeltaChunk" [],
                .call "actAppendDeltaChunk" [],
                .expect (.conj [(v "deltaChainDepth").eq (.int 2),
                                v "invAll"]),
                .call "actCompactDeltaChainToOne" [],
                .expect (.conj [(v "deltaChainDepth").eq (.int 1),
                                (v "compactionCount").eq (.int 1),
                                v "invAll"]),
                .call "actExecuteFocalIsolatedQuery" [],
                .expect (.conj [(v "focalIsolatedQueries").eq (.int 1),
                                v "invAll"]),
                .call "actApplySuper32FocalMask" [],
                .expect (.conj [(v "super32FocalMasksApplied").eq (.int 1),
                                v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invLaw19ZeroHistoricalBaseRewriteOnCompact",
            expr := (v "baseRewriteErr").eq (.int 0) },
          { name := "invLaw19ZeroZombieRevivalOrSummaryLoss",
            expr := (v "zombieOrLossErr").eq (.int 0) },
          { name := "invLaw19ZeroUnorderedRefOrBrokenParent",
            expr := (v "unorderedRefOrParentErr").eq (.int 0) },
          { name := "invLaw19ZeroSiblingBleedOrPromptInjection",
            expr := (v "siblingBleedOrPromptErr").eq (.int 0) },
          { name := "invLaw19ZeroDestructiveSiblingMutation",
            expr := (v "destructiveSiblingErr").eq (.int 0) },
          { name := "invLaw19ZeroSpineOrFocalMaskOverlap",
            expr := (v "spineOrFocalMaskOverlapErr").eq (.int 0) },
          { name := "invLaw19CompactionAndFocalProgressBounds",
            expr := .conj [(v "deltaChainDepth").ge (.int 0),
                           (v "compactionCount").ge (.int 0),
                           (v "focalIsolatedQueries").ge (.int 0),
                           (v "super32FocalMasksApplied").ge (.int 0)] } ],
      QntSpec.addActions
        [ { name := "actAppendDeltaChunk",
            guards := [(v "deltaChainDepth").lt (.int 24)],
            updates :=
              [ ("deltaChainDepth", (v "deltaChainDepth").add (.int 1)) ] },
          { name := "actCompactDeltaChainToOne",
            guards := [(v "deltaChainDepth").ge (.int 2),
                       (v "compactionCount").lt (.int 16)],
            updates :=
              [ ("deltaChainDepth", .int 1),
                ("compactionCount", (v "compactionCount").add (.int 1)) ] },
          { name := "actExecuteFocalIsolatedQuery",
            guards := [(v "deltaChainDepth").ge (.int 1),
                       (v "focalIsolatedQueries").lt (.int 16)],
            updates :=
              [ ("focalIsolatedQueries", (v "focalIsolatedQueries").add (.int 1)) ] },
          { name := "actApplySuper32FocalMask",
            guards := [(v "focalIsolatedQueries").ge (.int 1),
                       (v "super32FocalMasksApplied").lt (.int 16)],
            updates :=
              [ ("super32FocalMasksApplied", (v "super32FocalMasksApplied").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "deltaChainDepth",           ty := .int, init := .int 0 },
          { name := "compactionCount",           ty := .int, init := .int 0 },
          { name := "focalIsolatedQueries",      ty := .int, init := .int 0 },
          { name := "super32FocalMasksApplied",  ty := .int, init := .int 0 },
          { name := "baseRewriteErr",            ty := .int, init := .int 0 },
          { name := "zombieOrLossErr",           ty := .int, init := .int 0 },
          { name := "unorderedRefOrParentErr",   ty := .int, init := .int 0 },
          { name := "siblingBleedOrPromptErr",   ty := .int, init := .int 0 },
          { name := "destructiveSiblingErr",     ty := .int, init := .int 0 },
          { name := "spineOrFocalMaskOverlapErr", ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_delta_compaction_focal_isolation_spec")

def neg1BaseRewriteOnCompact : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_historical_base_mutated_during_compaction"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyMutateImmutableBaseDuringDeltaCompaction",
          guards := [(v "baseRewriteErr").eq (.int 0)],
          updates :=
            [ ("baseRewriteErr", (v "baseRewriteErr").add (.int 1)) ] } ]

def neg2ZombieOrSummaryLoss : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_compaction_revives_zombie_or_loses_verbatim"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyReviveDefeatedZombieOrDropVerbatimOnCompact",
          guards := [(v "zombieOrLossErr").eq (.int 0)],
          updates :=
            [ ("zombieOrLossErr", (v "zombieOrLossErr").add (.int 1)) ] } ]

def neg3UnorderedRefOrParent : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_compaction_ref_swap_before_children_or_bad_parent"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggySwapRefBeforeChildCommitOrBreakParentCid",
          guards := [(v "unorderedRefOrParentErr").eq (.int 0)],
          updates :=
            [ ("unorderedRefOrParentErr", (v "unorderedRefOrParentErr").add (.int 1)) ] } ]

def neg4SiblingBleedOrPrompt : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_focal_query_leaks_sibling_or_injects_prompt"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyLeakUnrelatedSiblingAnchorOrInjectPrompt",
          guards := [(v "siblingBleedOrPromptErr").eq (.int 0)],
          updates :=
            [ ("siblingBleedOrPromptErr", (v "siblingBleedOrPromptErr").add (.int 1)) ] } ]

def neg5DestructiveSibling : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_focal_isolation_destructively_defeats_sibling"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyPersistentlyDefeatIsolatedSiblingAnchor",
          guards := [(v "destructiveSiblingErr").eq (.int 0)],
          updates :=
            [ ("destructiveSiblingErr", (v "destructiveSiblingErr").add (.int 1)) ] } ]

def neg6SpineOrFocalOverlap : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg6_super32_mask_excludes_spine0_or_focal_block"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyExcludeSpineBlock0OrFocalTargetInSuper32",
          guards := [(v "spineOrFocalMaskOverlapErr").eq (.int 0)],
          updates :=
            [ ("spineOrFocalMaskOverlapErr", (v "spineOrFocalMaskOverlapErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1BaseRewriteOnCompact.vars = positiveSpec.vars ∧
    neg1BaseRewriteOnCompact.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2ZombieOrSummaryLoss.vars = positiveSpec.vars ∧
    neg2ZombieOrSummaryLoss.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3UnorderedRefOrParent.vars = positiveSpec.vars ∧
    neg3UnorderedRefOrParent.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4SiblingBleedOrPrompt.vars = positiveSpec.vars ∧
    neg4SiblingBleedOrPrompt.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5DestructiveSibling.vars = positiveSpec.vars ∧
    neg5DestructiveSibling.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6SpineOrFocalOverlap.vars = positiveSpec.vars ∧
    neg6SpineOrFocalOverlap.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_delta_compaction_focal_isolation_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsDeltaCompactionFocalIsolationSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1BaseRewriteOnCompact,
      neg2ZombieOrSummaryLoss,
      neg3UnorderedRefOrParent,
      neg4SiblingBleedOrPrompt,
      neg5DestructiveSibling,
      neg6SpineOrFocalOverlap ]
  deltaBase := some "ics_delta_compaction_focal_isolation_base"

end Kontinuum.QuintProjection.IcsDeltaCompactionFocalIsolation
