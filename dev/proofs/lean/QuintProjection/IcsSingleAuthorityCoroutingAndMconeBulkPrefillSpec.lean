import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Engineering Rules & POO Policies `ND-9a..9e`:
Single-Authority MoE Co-Routing Non-Stacking, Host-Slab Jacobi Lookahead
Expert Confinement, M-Cone Multi-Lane Bulk Suffix Prefill & Zero-CPU Blit
Scatter, Pool-Free Tight-MoE Tail-Verify Co-Routing, and Symmetric MAP
Prior-Confirmation Style Hysteresis
(`IcsSingleAuthorityCoroutingAndMconeBulkPrefillSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsSingleAuthorityCoroutingAndMconeBulkPrefill

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Nd9TraceState where
  liveEpoch              : Nat
  stageCap               : Nat
  activeUnion            : Nat
  mconeScatterNodes      : Nat
  priorConfirmCount      : Nat
  stackedCorouteErr      : Nat
  zeroWeightLeakErr      : Nat
  unconfinedLookaheadErr : Nat
  scatterOverlapErr      : Nat
  gdnRecycleBulkErr      : Nat
  zeroUlpTailPruneErr    : Nat
  outlierHijackErr       : Nat
  verifyRowMutatedErr    : Nat

inductive Nd9Effect where
  | bypassGpuCorouterUnderSlab
  | confineLookaheadToVerify
  | execMconeTreeScatter
  | execMconeGdnBulkReverse
  | execPoolFreeTailVerify
  | observeOutlierHoldPrior
  | confirmNativeDisplacePrior
  | bumpEpochReset

def nd9Inv (s : Nd9TraceState) : Prop :=
  s.activeUnion ≤ s.stageCap ∧
  s.mconeScatterNodes ≤ 64 ∧
  s.stackedCorouteErr = 0 ∧
  s.zeroWeightLeakErr = 0 ∧
  s.unconfinedLookaheadErr = 0 ∧
  s.scatterOverlapErr = 0 ∧
  s.gdnRecycleBulkErr = 0 ∧
  s.zeroUlpTailPruneErr = 0 ∧
  s.outlierHijackErr = 0 ∧
  s.verifyRowMutatedErr = 0

def nd9Auth (_s : Nd9TraceState) : Nd9Effect → Prop
  | _ => True

def nd9Transition (s : Nd9TraceState) : Nd9Effect → Nd9TraceState
  | .bypassGpuCorouterUnderSlab => s
  | .confineLookaheadToVerify =>
      { s with activeUnion := Nat.min s.stageCap 24 }
  | .execMconeTreeScatter =>
      { s with mconeScatterNodes := 49 }
  | .execMconeGdnBulkReverse =>
      { s with mconeScatterNodes := 26 }
  | .execPoolFreeTailVerify =>
      { s with activeUnion := Nat.min s.stageCap 36 }
  | .observeOutlierHoldPrior =>
      { s with priorConfirmCount := 1 }
  | .confirmNativeDisplacePrior =>
      { s with priorConfirmCount := 2 }
  | .bumpEpochReset =>
      { s with
          liveEpoch := s.liveEpoch + 1,
          activeUnion := 0,
          mconeScatterNodes := 0,
          priorConfirmCount := 0 }

@[instance_reducible]
def nd9Protocol : Protocol Nd9TraceState Nd9Effect where
  inv := nd9Inv
  authorized := nd9Auth
  transition := fun s e s' => s' = nd9Transition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩
    cases e <;> simp only [nd9Transition, nd9Inv, nd9Auth, Nat.min_def] at hauth ⊢
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩
    · refine ⟨?_, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩
      split <;> omega
    · exact ⟨h1, by omega, h3, h4, h5, h6, h7, h8, h9, h10⟩
    · exact ⟨h1, by omega, h3, h4, h5, h6, h7, h8, h9, h10⟩
    · refine ⟨?_, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩
      split <;> omega
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩
    · exact ⟨by omega, by omega, h3, h4, h5, h6, h7, h8, h9, h10⟩

theorem nd9_protocol_trace_sound
    {s0 s1 : Nd9TraceState} {tr : List Nd9Effect}
    (hinit : nd9Inv s0)
    (htr : AuthorizedTrace nd9Protocol.toEffectSystem s0 tr s1) :
    nd9Inv s1 :=
  nd9Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathSingleAuthorityCoroutingAndMconeBulkPrefillRun",
            steps :=
              [ .call "bypassGpuCorouterUnderSlab" [],
                .call "confineLookaheadToVerify" [],
                .call "execMconeTreeScatter" [],
                .call "execMconeGdnBulkReverse" [],
                .call "execPoolFreeTailVerify" [],
                .call "observeOutlierHoldPrior" [],
                .call "confirmNativeDisplacePrior" [],
                .call "bumpEpochReset" [],
                .expect (.conj
                  [ (v "activeUnion").le (v "stageCap"),
                    (v "mconeScatterNodes").le (.int 64),
                    (v "stackedCorouteErr").eq (.int 0),
                    (v "zeroWeightLeakErr").eq (.int 0),
                    (v "unconfinedLookaheadErr").eq (.int 0),
                    (v "scatterOverlapErr").eq (.int 0),
                    (v "gdnRecycleBulkErr").eq (.int 0),
                    (v "zeroUlpTailPruneErr").eq (.int 0),
                    (v "outlierHijackErr").eq (.int 0),
                    (v "verifyRowMutatedErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "nd9SingleAuthorityAndMconeBoundsInv",
            expr := .conj
              [ (v "activeUnion").le (v "stageCap"),
                (v "mconeScatterNodes").le (.int 64) ] },
          { name := "zeroNd9FaultsInv",
            expr := .conj
              [ (v "stackedCorouteErr").eq (.int 0),
                (v "zeroWeightLeakErr").eq (.int 0),
                (v "unconfinedLookaheadErr").eq (.int 0),
                (v "scatterOverlapErr").eq (.int 0),
                (v "gdnRecycleBulkErr").eq (.int 0),
                (v "zeroUlpTailPruneErr").eq (.int 0),
                (v "outlierHijackErr").eq (.int 0),
                (v "verifyRowMutatedErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "bypassGpuCorouterUnderSlab",
            guards := [],
            updates := [] },
          { name := "confineLookaheadToVerify",
            guards := [],
            updates := [ ("activeUnion", .int 24) ] },
          { name := "execMconeTreeScatter",
            guards := [],
            updates := [ ("mconeScatterNodes", .int 49) ] },
          { name := "execMconeGdnBulkReverse",
            guards := [],
            updates := [ ("mconeScatterNodes", .int 26) ] },
          { name := "execPoolFreeTailVerify",
            guards := [],
            updates := [ ("activeUnion", .int 36) ] },
          { name := "observeOutlierHoldPrior",
            guards := [],
            updates := [ ("priorConfirmCount", .int 1) ] },
          { name := "confirmNativeDisplacePrior",
            guards := [],
            updates := [ ("priorConfirmCount", .int 2) ] },
          { name := "bumpEpochReset",
            guards := [],
            updates :=
              [ ("liveEpoch", (v "liveEpoch").add (.int 1)),
                ("activeUnion", .int 0),
                ("mconeScatterNodes", .int 0),
                ("priorConfirmCount", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "liveEpoch",              ty := .int, init := .int 1 },
          { name := "stageCap",               ty := .int, init := .int 48 },
          { name := "activeUnion",            ty := .int, init := .int 0 },
          { name := "mconeScatterNodes",      ty := .int, init := .int 0 },
          { name := "priorConfirmCount",      ty := .int, init := .int 0 },
          { name := "stackedCorouteErr",      ty := .int, init := .int 0 },
          { name := "zeroWeightLeakErr",      ty := .int, init := .int 0 },
          { name := "unconfinedLookaheadErr", ty := .int, init := .int 0 },
          { name := "scatterOverlapErr",      ty := .int, init := .int 0 },
          { name := "gdnRecycleBulkErr",      ty := .int, init := .int 0 },
          { name := "zeroUlpTailPruneErr",    ty := .int, init := .int 0 },
          { name := "outlierHijackErr",       ty := .int, init := .int 0 },
          { name := "verifyRowMutatedErr",    ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_single_authority_corouting_and_mcone_bulk_prefill_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ND9-1..8`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1StackedGpuAndHostCoroute : QntSpec :=
  mkMutant "neg1_nd9_stacked_gpu_host_coroute" "attackStackedGpuHostCoroute" "stackedCorouteErr"

def neg2ZeroWeightLeakIntoHost : QntSpec :=
  mkMutant "neg2_nd9_zero_weight_leak" "attackZeroWeightLeak" "zeroWeightLeakErr"

def neg3UnconfinedLookaheadSpill : QntSpec :=
  mkMutant "neg3_nd9_unconfined_lookahead_spill" "attackUnconfinedLookaheadSpill" "unconfinedLookaheadErr"
    [ ("activeUnion", (v "stageCap").add (.int 16)) ]

def neg4MconeScatterOverlap : QntSpec :=
  mkMutant "neg4_nd9_mcone_scatter_overlap" "attackMconeScatterOverlap" "scatterOverlapErr"
    [ ("mconeScatterNodes", .int 72) ]

def neg5GdnBulkOnRecycledQueue : QntSpec :=
  mkMutant "neg5_nd9_gdn_bulk_recycled_queue" "attackGdnBulkRecycledQueue" "gdnRecycleBulkErr"

def neg6ZeroUlpTailPrune : QntSpec :=
  mkMutant "neg6_nd9_zero_ulp_tail_prune" "attackZeroUlpTailPrune" "zeroUlpTailPruneErr"

def neg7SingleOutlierPriorHijack : QntSpec :=
  mkMutant "neg7_nd9_single_outlier_hijack" "attackSingleOutlierHijack" "outlierHijackErr"

def neg8VerifyRowMutatedByConfinement : QntSpec :=
  mkMutant "neg8_nd9_verify_row_mutated" "attackVerifyRowMutated" "verifyRowMutatedErr"

private theorem mkMutant_preserves_oracle (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr)) :
    (mkMutant modName actionName errVar extraUpdates).vars = positiveSpec.vars ∧
    (mkMutant modName actionName errVar extraUpdates).invariants = positiveSpec.invariants := by
  unfold mkMutant
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg1_preserves_oracle :
    neg1StackedGpuAndHostCoroute.vars = positiveSpec.vars ∧
    neg1StackedGpuAndHostCoroute.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2ZeroWeightLeakIntoHost.vars = positiveSpec.vars ∧
    neg2ZeroWeightLeakIntoHost.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3UnconfinedLookaheadSpill.vars = positiveSpec.vars ∧
    neg3UnconfinedLookaheadSpill.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4MconeScatterOverlap.vars = positiveSpec.vars ∧
    neg4MconeScatterOverlap.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5GdnBulkOnRecycledQueue.vars = positiveSpec.vars ∧
    neg5GdnBulkOnRecycledQueue.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6ZeroUlpTailPrune.vars = positiveSpec.vars ∧
    neg6ZeroUlpTailPrune.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7SingleOutlierPriorHijack.vars = positiveSpec.vars ∧
    neg7SingleOutlierPriorHijack.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8VerifyRowMutatedByConfinement.vars = positiveSpec.vars ∧
    neg8VerifyRowMutatedByConfinement.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_single_authority_corouting_and_mcone_bulk_prefill_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsSingleAuthorityCoroutingAndMconeBulkPrefillSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1StackedGpuAndHostCoroute,
      neg2ZeroWeightLeakIntoHost,
      neg3UnconfinedLookaheadSpill,
      neg4MconeScatterOverlap,
      neg5GdnBulkOnRecycledQueue,
      neg6ZeroUlpTailPrune,
      neg7SingleOutlierPriorHijack,
      neg8VerifyRowMutatedByConfinement ]
  deltaBase := some "ics_single_authority_corouting_and_mcone_bulk_prefill_base"

end Kontinuum.QuintProjection.IcsSingleAuthorityCoroutingAndMconeBulkPrefill
