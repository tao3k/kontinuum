import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Unified Hole-DAG x `M-Cone` x Quotient-DFA
Zero-Serial No-Decode Closure (`ND-2a..2e`) (`IcsHoleDagMconeNodecodeClosureSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsHoleDagMconeNodecodeClosure

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Nd2TraceState where
  activeCutLen         : Nat
  gpuPos               : Nat
  accTurnRiskMnats     : Nat
  maxTurnRiskMnats     : Nat
  staleInCut           : Nat
  upstreamResolved     : Nat
  unresolvedDefeaters  : Nat
  dagWaves             : Nat
  serialBaselineWaves  : Nat
  causalDepErr         : Nat
  jointRiskErr         : Nat
  gdnOvershootErr      : Nat
  kvRewindDriftErr     : Nat
  cutPrefillRepeatErr  : Nat
  gdnRestoreSkipErr    : Nat
  waveExpansionErr     : Nat
  openProbeTaxErr      : Nat

inductive Nd2Effect where
  | skeletonZeroGpuAssembly
  | closedHoleShortlistWave
  | closedHoleFanoEscape
  | groundedOpenFpvWave
  | openSpanSpecKvRewind
  | dependentHoleAfterResolve
  | restoreCutAndGdnTip
  | resetTurnRisk

def nd2Inv (s : Nd2TraceState) : Prop :=
  s.accTurnRiskMnats ≤ s.maxTurnRiskMnats ∧
  s.dagWaves ≤ s.serialBaselineWaves ∧
  s.causalDepErr = 0 ∧
  s.jointRiskErr = 0 ∧
  s.gdnOvershootErr = 0 ∧
  s.kvRewindDriftErr = 0 ∧
  s.cutPrefillRepeatErr = 0 ∧
  s.gdnRestoreSkipErr = 0 ∧
  s.waveExpansionErr = 0 ∧
  s.openProbeTaxErr = 0

def nd2Auth (s : Nd2TraceState) : Nd2Effect → Prop
  | .skeletonZeroGpuAssembly =>
      True
  | .closedHoleShortlistWave =>
      s.staleInCut = 0 ∧ s.accTurnRiskMnats + 35 ≤ s.maxTurnRiskMnats
  | .closedHoleFanoEscape =>
      True
  | .groundedOpenFpvWave =>
      s.staleInCut = 0
  | .openSpanSpecKvRewind =>
      True
  | .dependentHoleAfterResolve =>
      s.upstreamResolved = 1 ∧ s.unresolvedDefeaters = 0
  | .restoreCutAndGdnTip =>
      True
  | .resetTurnRisk =>
      True

def nd2Transition (s : Nd2TraceState) : Nd2Effect → Nd2TraceState
  | .skeletonZeroGpuAssembly =>
      { s with serialBaselineWaves := s.serialBaselineWaves + 4 }
  | .closedHoleShortlistWave =>
      { s with
        accTurnRiskMnats := s.accTurnRiskMnats + 35,
        dagWaves := s.dagWaves + 1,
        serialBaselineWaves := s.serialBaselineWaves + 4,
        upstreamResolved := 1 }
  | .closedHoleFanoEscape =>
      { s with
        dagWaves := s.dagWaves + 4,
        serialBaselineWaves := s.serialBaselineWaves + 4 }
  | .groundedOpenFpvWave =>
      { s with
        dagWaves := s.dagWaves + 1,
        serialBaselineWaves := s.serialBaselineWaves + 12,
        upstreamResolved := 1 }
  | .openSpanSpecKvRewind =>
      { s with
        gpuPos := s.activeCutLen,
        dagWaves := s.dagWaves + 2,
        serialBaselineWaves := s.serialBaselineWaves + 6 }
  | .dependentHoleAfterResolve =>
      { s with
        dagWaves := s.dagWaves + 1,
        serialBaselineWaves := s.serialBaselineWaves + 8 }
  | .restoreCutAndGdnTip =>
      { s with gpuPos := s.activeCutLen }
  | .resetTurnRisk =>
      { s with
        accTurnRiskMnats := 0,
        gpuPos := s.activeCutLen,
        dagWaves := 0,
        serialBaselineWaves := 0 }

@[instance_reducible]
def nd2Protocol : Protocol Nd2TraceState Nd2Effect where
  inv := nd2Inv
  authorized := nd2Auth
  transition := fun s e s' => s' = nd2Transition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩
    cases e <;> simp only [nd2Transition, nd2Inv, nd2Auth] at hauth ⊢ <;> omega

theorem nd2_protocol_trace_sound
    {s0 s1 : Nd2TraceState} {tr : List Nd2Effect}
    (hinit : nd2Inv s0)
    (htr : AuthorizedTrace nd2Protocol.toEffectSystem s0 tr s1) :
    nd2Inv s1 :=
  nd2Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathHoleDagMconeNodecodeClosureRun",
            steps :=
              [ .call "skeletonZeroGpuAssembly" [],
                .call "closedHoleShortlistWave" [],
                .call "restoreCutAndGdnTip" [],
                .call "groundedOpenFpvWave" [],
                .call "restoreCutAndGdnTip" [],
                .call "openSpanSpecKvRewind" [],
                .call "dependentHoleAfterResolve" [],
                .call "closedHoleFanoEscape" [],
                .call "resetTurnRisk" [],
                .expect (.conj
                  [ (v "accTurnRiskMnats").le (v "maxTurnRiskMnats"),
                    (v "dagWaves").le (v "serialBaselineWaves"),
                    (v "causalDepErr").eq (.int 0),
                    (v "jointRiskErr").eq (.int 0),
                    (v "gdnOvershootErr").eq (.int 0),
                    (v "kvRewindDriftErr").eq (.int 0),
                    (v "cutPrefillRepeatErr").eq (.int 0),
                    (v "gdnRestoreSkipErr").eq (.int 0),
                    (v "waveExpansionErr").eq (.int 0),
                    (v "openProbeTaxErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "nd2RiskAndWaveDominanceInv",
            expr := .conj
              [ (v "accTurnRiskMnats").le (v "maxTurnRiskMnats"),
                (v "dagWaves").le (v "serialBaselineWaves") ] },
          { name := "zeroNd2FaultsInv",
            expr := .conj
              [ (v "causalDepErr").eq (.int 0),
                (v "jointRiskErr").eq (.int 0),
                (v "gdnOvershootErr").eq (.int 0),
                (v "kvRewindDriftErr").eq (.int 0),
                (v "cutPrefillRepeatErr").eq (.int 0),
                (v "gdnRestoreSkipErr").eq (.int 0),
                (v "waveExpansionErr").eq (.int 0),
                (v "openProbeTaxErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "skeletonZeroGpuAssembly",
            guards := [],
            updates :=
              [ ("serialBaselineWaves", .add (v "serialBaselineWaves") (.int 4)) ] },
          { name := "closedHoleShortlistWave",
            guards :=
              [ (v "staleInCut").eq (.int 0),
                ((v "accTurnRiskMnats").add (.int 35)).le (v "maxTurnRiskMnats") ],
            updates :=
              [ ("accTurnRiskMnats", (v "accTurnRiskMnats").add (.int 35)),
                ("dagWaves", (v "dagWaves").add (.int 1)),
                ("serialBaselineWaves", (v "serialBaselineWaves").add (.int 4)),
                ("upstreamResolved", .int 1) ] },
          { name := "closedHoleFanoEscape",
            guards := [],
            updates :=
              [ ("dagWaves", .add (v "dagWaves") (.int 4)),
                ("serialBaselineWaves", .add (v "serialBaselineWaves") (.int 4)) ] },
          { name := "groundedOpenFpvWave",
            guards := [ (v "staleInCut").eq (.int 0) ],
            updates :=
              [ ("dagWaves", .add (v "dagWaves") (.int 1)),
                ("serialBaselineWaves", .add (v "serialBaselineWaves") (.int 12)),
                ("upstreamResolved", .int 1) ] },
          { name := "openSpanSpecKvRewind",
            guards := [],
            updates :=
              [ ("gpuPos", v "activeCutLen"),
                ("dagWaves", .add (v "dagWaves") (.int 2)),
                ("serialBaselineWaves", .add (v "serialBaselineWaves") (.int 6)) ] },
          { name := "dependentHoleAfterResolve",
            guards :=
              [ (v "upstreamResolved").eq (.int 1),
                (v "unresolvedDefeaters").eq (.int 0) ],
            updates :=
              [ ("dagWaves", .add (v "dagWaves") (.int 1)),
                ("serialBaselineWaves", .add (v "serialBaselineWaves") (.int 8)) ] },
          { name := "restoreCutAndGdnTip",
            guards := [],
            updates := [ ("gpuPos", v "activeCutLen") ] },
          { name := "resetTurnRisk",
            guards := [],
            updates :=
              [ ("accTurnRiskMnats", .int 0),
                ("gpuPos", v "activeCutLen"),
                ("dagWaves", .int 0),
                ("serialBaselineWaves", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "activeCutLen",        ty := .int, init := .int 256 },
          { name := "gpuPos",              ty := .int, init := .int 256 },
          { name := "accTurnRiskMnats",    ty := .int, init := .int 0 },
          { name := "maxTurnRiskMnats",    ty := .int, init := .int 105 },
          { name := "staleInCut",          ty := .int, init := .int 0 },
          { name := "upstreamResolved",    ty := .int, init := .int 0 },
          { name := "unresolvedDefeaters", ty := .int, init := .int 0 },
          { name := "dagWaves",            ty := .int, init := .int 0 },
          { name := "serialBaselineWaves", ty := .int, init := .int 0 },
          { name := "causalDepErr",        ty := .int, init := .int 0 },
          { name := "jointRiskErr",        ty := .int, init := .int 0 },
          { name := "gdnOvershootErr",     ty := .int, init := .int 0 },
          { name := "kvRewindDriftErr",    ty := .int, init := .int 0 },
          { name := "cutPrefillRepeatErr", ty := .int, init := .int 0 },
          { name := "gdnRestoreSkipErr",   ty := .int, init := .int 0 },
          { name := "waveExpansionErr",    ty := .int, init := .int 0 },
          { name := "openProbeTaxErr",     ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_holedag_mcone_nodecode_closure_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ND2-1..8`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1UnresolvedCausalDep : QntSpec :=
  mkMutant "neg1_unresolved_causal_dep" "attackExecDependentBeforeResolve" "causalDepErr"

def neg2JointRiskOverflow : QntSpec :=
  mkMutant "neg2_joint_risk_overflow" "attackExceedJointTurnRisk" "jointRiskErr"
    [ ("accTurnRiskMnats", .int 120) ]

def neg3GdnSpecOvershoot : QntSpec :=
  mkMutant "neg3_gdn_spec_overshoot" "attackSpecOvershootOnGdnNoSlot" "gdnOvershootErr"

def neg4KvRewindDrift : QntSpec :=
  mkMutant "neg4_kv_rewind_drift" "attackSkipKvRewindAfterOvershoot" "kvRewindDriftErr"

def neg5RepeatCutPrefill : QntSpec :=
  mkMutant "neg5_repeat_cut_prefill" "attackRepeatCutPrefillBetweenHoles" "cutPrefillRepeatErr"

def neg6SkipGdnTipRestore : QntSpec :=
  mkMutant "neg6_skip_gdn_tip_restore" "attackSkipGdnTipRestore" "gdnRestoreSkipErr"

def neg7WaveExpansion : QntSpec :=
  mkMutant "neg7_wave_expansion" "attackExpandDagWavesOverSerial" "waveExpansionErr"
    [ ("dagWaves", .int 13), ("serialBaselineWaves", .int 12) ]

def neg8OpenProbeTax : QntSpec :=
  mkMutant "neg8_open_probe_tax" "attackChargeProbeTaxOnPureOpen" "openProbeTaxErr"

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
    neg1UnresolvedCausalDep.vars = positiveSpec.vars ∧
    neg1UnresolvedCausalDep.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2JointRiskOverflow.vars = positiveSpec.vars ∧
    neg2JointRiskOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3GdnSpecOvershoot.vars = positiveSpec.vars ∧
    neg3GdnSpecOvershoot.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4KvRewindDrift.vars = positiveSpec.vars ∧
    neg4KvRewindDrift.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5RepeatCutPrefill.vars = positiveSpec.vars ∧
    neg5RepeatCutPrefill.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6SkipGdnTipRestore.vars = positiveSpec.vars ∧
    neg6SkipGdnTipRestore.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7WaveExpansion.vars = positiveSpec.vars ∧
    neg7WaveExpansion.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8OpenProbeTax.vars = positiveSpec.vars ∧
    neg8OpenProbeTax.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_holedag_mcone_nodecode_closure_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHoleDagMconeNodecodeClosureSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1UnresolvedCausalDep,
      neg2JointRiskOverflow,
      neg3GdnSpecOvershoot,
      neg4KvRewindDrift,
      neg5RepeatCutPrefill,
      neg6SkipGdnTipRestore,
      neg7WaveExpansion,
      neg8OpenProbeTax ]
  deltaBase := some "ics_holedag_mcone_nodecode_closure_base"

end Kontinuum.QuintProjection.IcsHoleDagMconeNodecodeClosure
