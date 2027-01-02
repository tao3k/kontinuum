import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 10:
`Epistemic Causal Cut (1M / 10M / ∞ Logical -> O(|CausalCut|)
GPU EMUU-KV) × Output-Side Anti-Chatter Causal Admission Gate`
(`IcsEpistemicCausalCutAdmissionSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsEpistemicCausalCutAdmission

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law10State where
  logicalCorpusKToks   : Nat   -- logical `.org` SSOT size in thousands of tokens (scales 1,000 -> 10,000+)
  activeGpuCutToks     : Nat   -- physical GPU `EMUU-KV` working set (strictly bounded `<= 4096`)
  c4Linearized         : Bool
  shadowedStrippedCnt  : Nat
  admittedCausalNodes  : Nat
  evictedChatterKToks  : Nat
  summaryLossErr       : Nat
  chatterInGpuKvErr    : Nat
  c4OrderViolationErr  : Nat
  shadowedLeakErr      : Nat
  gpuBudgetOverflowErr : Nat

inductive Law10Effect where
  | ingestLogicalArchive (kToks : Nat)
  | resolveEpistemicCausalCut (cutToks : Nat) (shadowed : Nat)
  | commitTurnOutput (causalNodes : Nat) (chatterKToks : Nat)
  | packStoreCacheHitQuery

def law10Inv (s : Law10State) : Prop :=
  s.activeGpuCutToks ≤ 4096 ∧
  s.summaryLossErr = 0 ∧
  s.chatterInGpuKvErr = 0 ∧
  s.c4OrderViolationErr = 0 ∧
  s.shadowedLeakErr = 0 ∧
  s.gpuBudgetOverflowErr = 0

def law10Auth (s : Law10State) : Law10Effect → Prop
  | .ingestLogicalArchive _ => True
  | .resolveEpistemicCausalCut cutToks _ => s.logicalCorpusKToks > 0 ∧ cutToks ≤ 4096
  | .commitTurnOutput _ _ => True
  | .packStoreCacheHitQuery => s.c4Linearized = true

def law10Next (s : Law10State) : Law10Effect → Law10State
  | .ingestLogicalArchive kToks =>
      { s with logicalCorpusKToks := s.logicalCorpusKToks + kToks }
  | .resolveEpistemicCausalCut cutToks shadowed =>
      { s with
        activeGpuCutToks := cutToks,
        c4Linearized := true,
        shadowedStrippedCnt := s.shadowedStrippedCnt + shadowed }
  | .commitTurnOutput causalNodes chatterKToks =>
      { s with
        logicalCorpusKToks := s.logicalCorpusKToks + chatterKToks,
        admittedCausalNodes := s.admittedCausalNodes + causalNodes,
        evictedChatterKToks := s.evictedChatterKToks + chatterKToks }
  | .packStoreCacheHitQuery => s

@[instance_reducible]
def law10Protocol : Protocol Law10State Law10Effect where
  inv        := law10Inv
  authorized := law10Auth
  transition := fun s e s' => s' = law10Next s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hbud, h1, h2, h3, h4, h5⟩
    cases e with
    | ingestLogicalArchive _ => exact ⟨hbud, h1, h2, h3, h4, h5⟩
    | resolveEpistemicCausalCut cutToks _ =>
        exact ⟨hAuth.2, h1, h2, h3, h4, h5⟩
    | commitTurnOutput _ _ => exact ⟨hbud, h1, h2, h3, h4, h5⟩
    | packStoreCacheHitQuery => exact ⟨hbud, h1, h2, h3, h4, h5⟩

def law10Init : Law10State where
  logicalCorpusKToks   := 0
  activeGpuCutToks     := 0
  c4Linearized         := false
  shadowedStrippedCnt  := 0
  admittedCausalNodes  := 0
  evictedChatterKToks  := 0
  summaryLossErr       := 0
  chatterInGpuKvErr    := 0
  c4OrderViolationErr  := 0
  shadowedLeakErr      := 0
  gpuBudgetOverflowErr := 0

theorem law10Init_inv : law10Inv law10Init := by
  simp [law10Inv, law10Init]

theorem epistemicCausalCutAdmission_unbounded_trace_sound
    {s0 s1 : Law10State} {tr : List Law10Effect}
    (hinit : law10Protocol.inv s0)
    (htr : AuthorizedTrace law10Protocol.toEffectSystem s0 tr s1) :
    law10Inv s1 :=
  law10Protocol.trace_sound hinit htr

/-! ## 2. Composable `LeanPoo.Quint` POO `QntSpec` (Single Source of Truth) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "oneMillionLogicalToEpistemicCausalCutAndAntiChatterRun",
            steps :=
              [ .call "actIngestOneMillionLogicalTokens" [],
                .expect (.conj [(v "logicalCorpusKToks").eq (.int 1000), (v "activeGpuCutToks").eq (.int 0), v "invAll"]),
                .call "actResolveEpistemicCausalCut" [],
                .expect (.conj [(v "c4Linearized").eq (.int 1), (v "activeGpuCutToks").eq (.int 2048), (v "shadowedStrippedCnt").eq (.int 3), v "invAll"]),
                .call "actCommitTurnWithAntiChatterGate" [],
                .expect (.conj [(v "admittedCausalNodes").eq (.int 2), (v "evictedChatterKToks").eq (.int 4), (v "chatterInGpuKvErr").eq (.int 0), v "invAll"]),
                .call "actIngestOneMillionLogicalTokens" [],
                .expect (.conj [(v "logicalCorpusKToks").eq (.int 2004), (v "activeGpuCutToks").eq (.int 2048), v "invAll"]),
                .call "actPackStoreCacheHitQuery" [],
                .expect (.conj [(v "activeGpuCutToks").eq (.int 2048), v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invGpuCutStrictlyBoundedIndependentOfLogicalScale",
            expr := (v "activeGpuCutToks").le (.int 4096) },
          { name := "invZeroLossySummarization",
            expr := (v "summaryLossErr").eq (.int 0) },
          { name := "invZeroChatterInGpuKv",
            expr := (v "chatterInGpuKvErr").eq (.int 0) },
          { name := "invZeroC4OrderOrShadowLeak",
            expr := .and ((v "c4OrderViolationErr").eq (.int 0)) ((v "shadowedLeakErr").eq (.int 0)) },
          { name := "invZeroGpuBudgetOverflow",
            expr := (v "gpuBudgetOverflowErr").eq (.int 0) } ],
      QntSpec.addActions
        [ { name := "actIngestOneMillionLogicalTokens",
            guards := [(v "logicalCorpusKToks").lt (.int 10000)],
            updates :=
              [ ("logicalCorpusKToks", (v "logicalCorpusKToks").add (.int 1000)) ] },
          { name := "actResolveEpistemicCausalCut",
            guards :=
              [ (v "logicalCorpusKToks").gt (.int 0),
                (v "shadowedStrippedCnt").lt (.int 32) ],
            updates :=
              [ ("activeGpuCutToks", .int 2048),
                ("c4Linearized", .int 1),
                ("shadowedStrippedCnt", (v "shadowedStrippedCnt").add (.int 3)) ] },
          { name := "actCommitTurnWithAntiChatterGate",
            guards :=
              [ (v "admittedCausalNodes").lt (.int 32),
                (v "evictedChatterKToks").lt (.int 64) ],
            updates :=
              [ ("logicalCorpusKToks", (v "logicalCorpusKToks").add (.int 4)),
                ("admittedCausalNodes", (v "admittedCausalNodes").add (.int 2)),
                ("evictedChatterKToks", (v "evictedChatterKToks").add (.int 4)) ] },
          { name := "actPackStoreCacheHitQuery",
            guards := [(v "c4Linearized").eq (.int 1)],
            updates := [] } ],
      QntSpec.addVars
        [ { name := "logicalCorpusKToks",   ty := .int, init := .int 0 },
          { name := "activeGpuCutToks",     ty := .int, init := .int 0 },
          { name := "c4Linearized",         ty := .int, init := .int 0 },
          { name := "shadowedStrippedCnt",  ty := .int, init := .int 0 },
          { name := "admittedCausalNodes",  ty := .int, init := .int 0 },
          { name := "evictedChatterKToks",  ty := .int, init := .int 0 },
          { name := "summaryLossErr",       ty := .int, init := .int 0 },
          { name := "chatterInGpuKvErr",    ty := .int, init := .int 0 },
          { name := "c4OrderViolationErr",  ty := .int, init := .int 0 },
          { name := "shadowedLeakErr",      ty := .int, init := .int 0 },
          { name := "gpuBudgetOverflowErr", ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_epistemic_causal_cut_admission_spec")

/-! ## 3. Five Kernel-Checked Oracle-Preserving Red-Team Delta Mutants (`neg1..neg5`) -/

def neg1EagerFlatMountOverflow : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_eager_flat_1m_mount_overflow"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyEagerFlatMountAllOneMillionTokens",
          guards := [(v "gpuBudgetOverflowErr").eq (.int 0)],
          updates :=
            [ ("activeGpuCutToks", .int 1000000),
              ("gpuBudgetOverflowErr", (v "gpuBudgetOverflowErr").add (.int 1)) ] } ]

def neg2LossyProseSummaryCompression : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_lossy_prose_summary_compression"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyRoughSummaryReplacesVerbatimFacts",
          guards := [(v "summaryLossErr").eq (.int 0)],
          updates :=
            [ ("summaryLossErr", (v "summaryLossErr").add (.int 1)) ] } ]

def neg3UnreversedC4PremiseOrderViolation : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_unreversed_c4_premise_order_violation"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyMountDependentBeforePremise",
          guards := [(v "c4OrderViolationErr").eq (.int 0)],
          updates :=
            [ ("c4OrderViolationErr", (v "c4OrderViolationErr").add (.int 1)) ] } ]

def neg4ShadowedSupersededDraftLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_shadowed_superseded_draft_leak"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyMountSupersededObsoleteDraftIntoGpuKv",
          guards := [(v "shadowedLeakErr").eq (.int 0)],
          updates :=
            [ ("shadowedLeakErr", (v "shadowedLeakErr").add (.int 1)) ] } ]

def neg5RawChatterAccumulatedInGpuKv : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_raw_chatter_accumulated_in_gpu_kv"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyDumpUnfilteredLlmChatterIntoGpuKv",
          guards := [(v "chatterInGpuKvErr").eq (.int 0)],
          updates :=
            [ ("chatterInGpuKvErr", (v "chatterInGpuKvErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1EagerFlatMountOverflow.vars = positiveSpec.vars ∧
    neg1EagerFlatMountOverflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2LossyProseSummaryCompression.vars = positiveSpec.vars ∧
    neg2LossyProseSummaryCompression.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3UnreversedC4PremiseOrderViolation.vars = positiveSpec.vars ∧
    neg3UnreversedC4PremiseOrderViolation.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4ShadowedSupersededDraftLeak.vars = positiveSpec.vars ∧
    neg4ShadowedSupersededDraftLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5RawChatterAccumulatedInGpuKv.vars = positiveSpec.vars ∧
    neg5RawChatterAccumulatedInGpuKv.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_epistemic_causal_cut_admission_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsEpistemicCausalCutAdmissionSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1EagerFlatMountOverflow,
      neg2LossyProseSummaryCompression,
      neg3UnreversedC4PremiseOrderViolation,
      neg4ShadowedSupersededDraftLeak,
      neg5RawChatterAccumulatedInGpuKv ]
  deltaBase := some "ics_epistemic_causal_cut_admission_base"

end Kontinuum.QuintProjection.IcsEpistemicCausalCutAdmission
