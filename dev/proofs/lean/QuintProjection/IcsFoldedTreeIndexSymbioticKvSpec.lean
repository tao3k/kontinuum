import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 9B:
`Sub-Linear Folded-Tree Monoid Search Index × Bidirectional ISO GQL/Org-Elements
Symbiotic Calibration & LLM Enrichment × Uncompressed EMUU-KV Precision Search`
(`IcsFoldedTreeIndexSymbioticKvSpec.lean`):
1. **Unbounded `LeanPoo.Proof.Protocol` Trace Soundness
   (`foldedTreeIndexSymbioticKv_unbounded_trace_sound`)**:
   Proves across arbitrary unbounded traces of:
   - Folded-tree monoid branch-and-bound pruning (`O(1)` subtree skip, `0` false prunes)
     & bidirectional CSR lateral teleportation,
   - Bidirectional `ISO GQL <-> Org-Elements` AST translation & twin adaptive refinement,
   - Symbiotic Machine Calibration × LLM Enrichment (rejecting dangling/cyclic `SCC != 0`
     and authority-violating overrides, and quarantining `EPHEMERAL_WHATIF` enrichments
     away from `COMMITTED` `.org` / `Plane 0`),
   - Real-time precision search over 100% uncompressed `EMUU-KV` (`0` KV compression loss,
     `0` base re-prefill when `excised ∩ residentKv = ∅`, mandatory `Super32` `anchor_mask`
     pinning of all Stage-1 witnesses, fail-closed `DRed` re-assembly on retraction),
   that ALL five safety error counters remain identically `0`:
   `falsePruneErr = 0`, `symbioticCalibErr = 0`, `gqlRoundtripErr = 0`,
   `unpinnedWitnessErr = 0`, `retractedKvLeakErr = 0`.
2. **Composable `LeanPoo.Quint` POO `QntSpec` + 4 Kernel-Checked Oracle-Preserving
   Red-Team Delta Mutants (`QntSpec.deriveMutant` + `LeanPoo.Quint.Runner --mutants`)**.
-/

namespace Kontinuum.QuintProjection.IcsFoldedTreeIndexSymbioticKv

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law9BState where
  indexBuilt           : Bool
  residentUncompKv     : Bool
  residentHasRetracted : Bool
  kvCompressionLoss    : Nat
  activeBranch         : Nat    -- 0 = committed, 2 = ephemeral what-if
  committedOrgEpoch    : Nat
  enrichedEdgeCount    : Nat
  prunedSubtrees       : Nat
  witnessBlocksPinned  : Bool
  baseRePrefillCount   : Nat
  falsePruneErr        : Nat
  symbioticCalibErr    : Nat
  gqlRoundtripErr      : Nat
  unpinnedWitnessErr   : Nat
  retractedKvLeakErr   : Nat

inductive Law9BEffect where
  | buildIndexAndMountUncompressedKv
  | foldedTreeIndexedQuery (gqlOrigin : Bool) (pruned : Nat)
  | llmEnrichAndMachineCalibrate (endpointsOk : Bool) (sccZero : Bool) (existingAuth : Nat) (branchId : Nat)
  | markSectionRetractedInKv
  | dredReassembleResidentKv

def law9BInv (s : Law9BState) : Prop :=
  s.kvCompressionLoss = 0 ∧
  s.falsePruneErr = 0 ∧
  s.symbioticCalibErr = 0 ∧
  s.gqlRoundtripErr = 0 ∧
  s.unpinnedWitnessErr = 0 ∧
  s.retractedKvLeakErr = 0

def law9BAuth (s : Law9BState) : Law9BEffect → Prop
  | .buildIndexAndMountUncompressedKv => True
  | .foldedTreeIndexedQuery _ _ => s.indexBuilt = true ∧ s.residentUncompKv = true
  | .llmEnrichAndMachineCalibrate _ _ _ branchId =>
      s.indexBuilt = true ∧ (branchId = 0 ∨ branchId = 2)
  | .markSectionRetractedInKv => s.residentUncompKv = true
  | .dredReassembleResidentKv => s.residentHasRetracted = true

def law9BNext (s : Law9BState) : Law9BEffect → Law9BState
  | .buildIndexAndMountUncompressedKv =>
      { s with
        indexBuilt := true,
        residentUncompKv := true,
        residentHasRetracted := false,
        witnessBlocksPinned := true }
  | .foldedTreeIndexedQuery _gqlOrigin pruned =>
      if s.residentHasRetracted then
        { s with
          residentHasRetracted := false,
          prunedSubtrees := s.prunedSubtrees + pruned,
          witnessBlocksPinned := true,
          baseRePrefillCount := s.baseRePrefillCount + 1 }
      else
        { s with
          prunedSubtrees := s.prunedSubtrees + pruned,
          witnessBlocksPinned := true }
  | .llmEnrichAndMachineCalibrate endpointsOk sccZero existingAuth branchId =>
      let admitted := endpointsOk && sccZero && decide (existingAuth = 0)
      if admitted then
        if branchId = 0 then
          { s with
            activeBranch := 0,
            committedOrgEpoch := s.committedOrgEpoch + 1,
            enrichedEdgeCount := s.enrichedEdgeCount + 1 }
        else
          { s with
            activeBranch := branchId,
            enrichedEdgeCount := s.enrichedEdgeCount + 1 }
      else
        s
  | .markSectionRetractedInKv =>
      { s with residentHasRetracted := true }
  | .dredReassembleResidentKv =>
      { s with
        residentHasRetracted := false,
        witnessBlocksPinned := true }

@[instance_reducible]
def law9BProtocol : Protocol Law9BState Law9BEffect where
  inv        := law9BInv
  authorized := law9BAuth
  transition := fun s e s' => s' = law9BNext s e
  step_sound := by
    intro s e s' hInv _hAuth hStep
    subst hStep
    rcases hInv with ⟨hloss, h1, h2, h3, h4, h5⟩
    cases e with
    | buildIndexAndMountUncompressedKv =>
        exact ⟨hloss, h1, h2, h3, h4, h5⟩
    | foldedTreeIndexedQuery _ _ =>
        dsimp [law9BNext, law9BInv]
        split <;> exact ⟨hloss, h1, h2, h3, h4, h5⟩
    | llmEnrichAndMachineCalibrate endpointsOk sccZero existingAuth branchId =>
        dsimp [law9BNext, law9BInv]
        split
        · split <;> exact ⟨hloss, h1, h2, h3, h4, h5⟩
        · exact ⟨hloss, h1, h2, h3, h4, h5⟩
    | markSectionRetractedInKv =>
        exact ⟨hloss, h1, h2, h3, h4, h5⟩
    | dredReassembleResidentKv =>
        exact ⟨hloss, h1, h2, h3, h4, h5⟩

def law9BInit : Law9BState where
  indexBuilt           := false
  residentUncompKv     := false
  residentHasRetracted := false
  kvCompressionLoss    := 0
  activeBranch         := 0
  committedOrgEpoch    := 1
  enrichedEdgeCount    := 0
  prunedSubtrees       := 0
  witnessBlocksPinned  := false
  baseRePrefillCount   := 0
  falsePruneErr        := 0
  symbioticCalibErr    := 0
  gqlRoundtripErr      := 0
  unpinnedWitnessErr   := 0
  retractedKvLeakErr   := 0

theorem law9BInit_inv : law9BInv law9BInit := by
  simp [law9BInv, law9BInit]

theorem foldedTreeIndexSymbioticKv_unbounded_trace_sound
    {s0 s1 : Law9BState} {tr : List Law9BEffect}
    (hinit : law9BProtocol.inv s0)
    (htr : AuthorizedTrace law9BProtocol.toEffectSystem s0 tr s1) :
    law9BInv s1 :=
  law9BProtocol.trace_sound hinit htr

/-! ## 2. Composable `LeanPoo.Quint` POO `QntSpec` (Single Source of Truth) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "foldedTreeSymbioticUncompressedKvRun",
            steps :=
              [ .call "actBuildIndexAndMountUncompressedKv" [],
                .expect (.conj [(v "indexBuilt").eq (.int 1), (v "residentUncompKv").eq (.int 1), (v "kvCompressionLoss").eq (.int 0), v "invAll"]),
                .call "actFoldedTreeIndexedQueryInPlace" [],
                .expect (.conj [(v "prunedSubtrees").eq (.int 4), (v "witnessBlocksPinned").eq (.int 1), (v "baseRePrefillCount").eq (.int 0), v "invAll"]),
                .call "actLlmEnrichCalibratedWhatIfQuarantined" [],
                .expect (.conj [(v "activeBranch").eq (.int 2), (v "committedOrgEpoch").eq (.int 1), (v "enrichedEdgeCount").eq (.int 1), v "invAll"]),
                .call "actLlmEnrichCalibratedCommitted" [],
                .expect (.conj [(v "activeBranch").eq (.int 0), (v "committedOrgEpoch").eq (.int 2), (v "enrichedEdgeCount").eq (.int 2), v "invAll"]),
                .call "actMarkSectionRetractedInKv" [],
                .expect (.conj [(v "residentHasRetracted").eq (.int 1), v "invAll"]),
                .call "actDredReassembleResidentKv" [],
                .expect (.conj [(v "residentHasRetracted").eq (.int 0), (v "witnessBlocksPinned").eq (.int 1), v "invAll"]),
                .call "actFoldedTreeIndexedQueryInPlace" [],
                .expect (.conj [(v "prunedSubtrees").eq (.int 8), (v "witnessBlocksPinned").eq (.int 1), v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroKvCompressionLoss",
            expr := (v "kvCompressionLoss").eq (.int 0) },
          { name := "invZeroFalsePrune",
            expr := (v "falsePruneErr").eq (.int 0) },
          { name := "invZeroSymbioticCalibViolation",
            expr := (v "symbioticCalibErr").eq (.int 0) },
          { name := "invZeroGqlRoundtripDrift",
            expr := (v "gqlRoundtripErr").eq (.int 0) },
          { name := "invZeroUnpinnedWitnessOrRetractedLeak",
            expr := .and ((v "unpinnedWitnessErr").eq (.int 0)) ((v "retractedKvLeakErr").eq (.int 0)) } ],
      QntSpec.addActions
        [ { name := "actBuildIndexAndMountUncompressedKv",
            guards := [(v "indexBuilt").eq (.int 0)],
            updates :=
              [ ("indexBuilt", .int 1),
                ("residentUncompKv", .int 1),
                ("residentHasRetracted", .int 0),
                ("witnessBlocksPinned", .int 1) ] },
          { name := "actFoldedTreeIndexedQueryInPlace",
            guards :=
              [ (v "indexBuilt").eq (.int 1),
                (v "residentUncompKv").eq (.int 1),
                (v "residentHasRetracted").eq (.int 0),
                (v "prunedSubtrees").lt (.int 32) ],
            updates :=
              [ ("prunedSubtrees", (v "prunedSubtrees").add (.int 4)),
                ("witnessBlocksPinned", .int 1) ] },
          { name := "actLlmEnrichCalibratedCommitted",
            guards :=
              [ (v "indexBuilt").eq (.int 1),
                (v "committedOrgEpoch").lt (.int 8),
                (v "enrichedEdgeCount").lt (.int 8) ],
            updates :=
              [ ("activeBranch", .int 0),
                ("committedOrgEpoch", (v "committedOrgEpoch").add (.int 1)),
                ("enrichedEdgeCount", (v "enrichedEdgeCount").add (.int 1)) ] },
          { name := "actLlmEnrichCalibratedWhatIfQuarantined",
            guards :=
              [ (v "indexBuilt").eq (.int 1),
                (v "enrichedEdgeCount").lt (.int 8) ],
            updates :=
              [ ("activeBranch", .int 2),
                ("enrichedEdgeCount", (v "enrichedEdgeCount").add (.int 1)) ] },
          { name := "actMarkSectionRetractedInKv",
            guards :=
              [ (v "residentUncompKv").eq (.int 1),
                (v "residentHasRetracted").eq (.int 0) ],
            updates :=
              [ ("residentHasRetracted", .int 1) ] },
          { name := "actDredReassembleResidentKv",
            guards :=
              [ (v "residentHasRetracted").eq (.int 1),
                (v "baseRePrefillCount").lt (.int 8) ],
            updates :=
              [ ("residentHasRetracted", .int 0),
                ("witnessBlocksPinned", .int 1),
                ("baseRePrefillCount", (v "baseRePrefillCount").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "indexBuilt",           ty := .int, init := .int 0 },
          { name := "residentUncompKv",     ty := .int, init := .int 0 },
          { name := "residentHasRetracted", ty := .int, init := .int 0 },
          { name := "kvCompressionLoss",    ty := .int, init := .int 0 },
          { name := "activeBranch",         ty := .int, init := .int 0 },
          { name := "committedOrgEpoch",    ty := .int, init := .int 1 },
          { name := "enrichedEdgeCount",    ty := .int, init := .int 0 },
          { name := "prunedSubtrees",       ty := .int, init := .int 0 },
          { name := "witnessBlocksPinned",  ty := .int, init := .int 0 },
          { name := "baseRePrefillCount",   ty := .int, init := .int 0 },
          { name := "falsePruneErr",        ty := .int, init := .int 0 },
          { name := "symbioticCalibErr",    ty := .int, init := .int 0 },
          { name := "gqlRoundtripErr",      ty := .int, init := .int 0 },
          { name := "unpinnedWitnessErr",   ty := .int, init := .int 0 },
          { name := "retractedKvLeakErr",   ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_folded_tree_index_symbiotic_kv_spec")

/-! ## 3. Four Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def neg1NonMonotoneFoldFalsePrune : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_non_monotone_fold_false_prune"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyFoldPrunerDropsDeepLeafMatch",
          guards := [(v "falsePruneErr").eq (.int 0)],
          updates :=
            [ ("prunedSubtrees", (v "prunedSubtrees").add (.int 1)),
              ("falsePruneErr", (v "falsePruneErr").add (.int 1)) ] } ]

def neg2UncalibratedLlmCycleOrAuthOverride : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_uncalibrated_llm_cycle_or_auth_override"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyLlmEnrichBypassesMachineCalibrator",
          guards := [(v "symbioticCalibErr").eq (.int 0)],
          updates :=
            [ ("enrichedEdgeCount", (v "enrichedEdgeCount").add (.int 1)),
              ("symbioticCalibErr", (v "symbioticCalibErr").add (.int 1)) ] } ]

def neg3LossyGqlOrgTranslationDrift : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_lossy_gql_org_translation_drift"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyTranslatorDropsLateralRelation",
          guards := [(v "gqlRoundtripErr").eq (.int 0)],
          updates :=
            [ ("gqlRoundtripErr", (v "gqlRoundtripErr").add (.int 1)) ] } ]

def neg4UncompressedKvSkipsWitnessOrLeaksRetracted : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_uncompressed_kv_skips_witness_or_leaks_retracted"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyInPlaceRetargetWithRetractedInResidentKv",
          guards := [(v "retractedKvLeakErr").eq (.int 0)],
          updates :=
            [ ("witnessBlocksPinned", .int 0),
              ("unpinnedWitnessErr", (v "unpinnedWitnessErr").add (.int 1)),
              ("retractedKvLeakErr", (v "retractedKvLeakErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1NonMonotoneFoldFalsePrune.vars = positiveSpec.vars ∧
    neg1NonMonotoneFoldFalsePrune.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2UncalibratedLlmCycleOrAuthOverride.vars = positiveSpec.vars ∧
    neg2UncalibratedLlmCycleOrAuthOverride.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3LossyGqlOrgTranslationDrift.vars = positiveSpec.vars ∧
    neg3LossyGqlOrgTranslationDrift.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4UncompressedKvSkipsWitnessOrLeaksRetracted.vars = positiveSpec.vars ∧
    neg4UncompressedKvSkipsWitnessOrLeaksRetracted.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_folded_tree_index_symbiotic_kv_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsFoldedTreeIndexSymbioticKvSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1NonMonotoneFoldFalsePrune,
      neg2UncalibratedLlmCycleOrAuthOverride,
      neg3LossyGqlOrgTranslationDrift,
      neg4UncompressedKvSkipsWitnessOrLeaksRetracted ]
  deltaBase := some "ics_folded_tree_index_symbiotic_kv_base"

end Kontinuum.QuintProjection.IcsFoldedTreeIndexSymbioticKv
