import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 34:
Prefix-Monotonic C4 Causal-Cut LCP Delta Mounting, Model-Native Grounded
Empty-Thought Closure & Defeat-Fenced ORG/GQL Fact-Skeleton Copula-Bridge
OOPP Speculative Verification (`IcsFactSeededOoppAndLcpCutSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsFactSeededOoppAndLcpCut

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure FgTraceState where
  mountedLen         : Nat
  lcpReused          : Nat
  gdnLiveSlots       : Nat
  cutAdmitted        : Nat
  staleInCut         : Nat
  enableThinking     : Nat
  emptyThoughtDelta  : Nat
  focalFactsIndexed  : Nat
  cutIndexPasses     : Nat
  hwCap              : Nat
  treeNodes          : Nat
  missStreak         : Nat
  circuitOpen        : Nat
  unverifiedSpliced  : Nat
  lcpMutatedErr      : Nat
  lcpDefeatedErr     : Nat
  thinkBypassErr     : Nat
  staleBypassErr     : Nat
  factFenceErr       : Nat
  treeBoundsErr      : Nat
  zeroUlpBypassErr   : Nat
  circuitIgnoreErr   : Nat

inductive FgEffect where
  | mountFreshCut
  | mountLcpDeltaCut
  | toggleEnableThinking
  | applyGroundedEmptyThoughtClosure
  | seedDefeatFencedFocalFacts
  | runFactSkeletonWaveHit
  | runFactSkeletonWaveMiss
  | resetOnDefeatOrReload

def fgInv (s : FgTraceState) : Prop :=
  s.lcpReused ≤ s.mountedLen ∧
  s.gdnLiveSlots = s.mountedLen ∧
  s.cutIndexPasses ≤ 1 ∧
  (s.enableThinking = 1 → s.emptyThoughtDelta = 0) ∧
  (s.staleInCut > 0 → s.emptyThoughtDelta = 0) ∧
  (s.cutAdmitted = 0 → s.emptyThoughtDelta = 0) ∧
  s.hwCap ≥ 1 ∧
  s.treeNodes ≥ 1 ∧
  s.treeNodes ≤ s.hwCap ∧
  (s.circuitOpen = 1 → s.treeNodes = 1) ∧
  (s.missStreak ≥ 2 → s.circuitOpen = 1) ∧
  s.unverifiedSpliced = 0 ∧
  s.lcpMutatedErr = 0 ∧
  s.lcpDefeatedErr = 0 ∧
  s.thinkBypassErr = 0 ∧
  s.staleBypassErr = 0 ∧
  s.factFenceErr = 0 ∧
  s.treeBoundsErr = 0 ∧
  s.zeroUlpBypassErr = 0 ∧
  s.circuitIgnoreErr = 0

def fgAuth (s : FgTraceState) : FgEffect → Prop
  | .mountFreshCut =>
      s.unverifiedSpliced = 0
  | .mountLcpDeltaCut =>
      s.mountedLen ≥ 1 ∧ s.mountedLen < 4 ∧ s.staleInCut = 0 ∧ s.cutAdmitted = 1
  | .toggleEnableThinking =>
      s.unverifiedSpliced = 0
  | .applyGroundedEmptyThoughtClosure =>
      s.cutAdmitted = 1 ∧ s.staleInCut = 0 ∧ s.enableThinking = 0
  | .seedDefeatFencedFocalFacts =>
      s.cutAdmitted = 1 ∧ s.staleInCut = 0
  | .runFactSkeletonWaveHit =>
      s.circuitOpen = 0 ∧ s.focalFactsIndexed ≥ 1 ∧ s.hwCap ≥ 8
  | .runFactSkeletonWaveMiss =>
      s.circuitOpen = 0 ∧ s.hwCap ≥ 4
  | .resetOnDefeatOrReload =>
      s.unverifiedSpliced = 0

def fgStep (s : FgTraceState) : FgEffect → FgTraceState
  | .mountFreshCut =>
      { s with
        mountedLen := 1, lcpReused := 0, gdnLiveSlots := 1,
        cutAdmitted := 1, staleInCut := 0, emptyThoughtDelta := 0,
        cutIndexPasses := 1, treeNodes := 1, missStreak := 0, circuitOpen := 0 }
  | .mountLcpDeltaCut =>
      { s with
        lcpReused := s.mountedLen,
        mountedLen := s.mountedLen + 1,
        gdnLiveSlots := s.mountedLen + 1,
        cutIndexPasses := 1,
        emptyThoughtDelta := 0,
        treeNodes := 1,
        missStreak := 0,
        circuitOpen := 0 }
  | .toggleEnableThinking =>
      { s with
        enableThinking := if s.enableThinking = 0 then 1 else 0,
        emptyThoughtDelta := 0 }
  | .applyGroundedEmptyThoughtClosure =>
      { s with emptyThoughtDelta := 3 }
  | .seedDefeatFencedFocalFacts =>
      { s with focalFactsIndexed := 4, cutIndexPasses := 1 }
  | .runFactSkeletonWaveHit =>
      { s with treeNodes := 8, missStreak := 0, circuitOpen := 0 }
  | .runFactSkeletonWaveMiss =>
      if s.missStreak + 1 ≥ 2 then
        { s with treeNodes := 1, missStreak := s.missStreak + 1, circuitOpen := 1 }
      else
        { s with treeNodes := 4, missStreak := s.missStreak + 1, circuitOpen := 0 }
  | .resetOnDefeatOrReload =>
      { s with
        mountedLen := 0, lcpReused := 0, gdnLiveSlots := 0,
        cutAdmitted := 0, staleInCut := 0, emptyThoughtDelta := 0,
        focalFactsIndexed := 0, cutIndexPasses := 0,
        treeNodes := 1, missStreak := 0, circuitOpen := 0 }

def fgInit : FgTraceState :=
  { mountedLen := 0, lcpReused := 0, gdnLiveSlots := 0,
    cutAdmitted := 0, staleInCut := 0, enableThinking := 0,
    emptyThoughtDelta := 0, focalFactsIndexed := 0, cutIndexPasses := 0,
    hwCap := 8, treeNodes := 1, missStreak := 0, circuitOpen := 0,
    unverifiedSpliced := 0,
    lcpMutatedErr := 0, lcpDefeatedErr := 0, thinkBypassErr := 0,
    staleBypassErr := 0, factFenceErr := 0, treeBoundsErr := 0,
    zeroUlpBypassErr := 0, circuitIgnoreErr := 0 }

@[instance_reducible]
def fgProtocol : Protocol FgTraceState FgEffect where
  inv := fgInv
  authorized := fgAuth
  transition := fun s e s' => s' = fgStep s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with
      ⟨hLcp, hGdn, hPass, hEth, hStale, hAdm, hCap1, hTn1, hTnCap, hCirc, hMs,
       hUnv, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    cases e <;> dsimp only [fgStep, fgInv, fgAuth] at hAuth ⊢
    all_goals
      try split
      all_goals
        try dsimp only
        refine ⟨by omega, by omega, by omega,
                by intro _; omega, by intro _; omega, by intro _; omega,
                by omega, by omega, by omega,
                by intro _; omega, by intro _; omega,
                by omega,
                hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩

theorem fgInit_inv : fgInv fgInit := by
  dsimp only [fgInv, fgInit]
  refine ⟨by omega, by omega, by omega,
          by intro _; omega, by intro _; omega, by intro _; omega,
          by omega, by omega, by omega,
          by intro _; omega, by intro _; omega,
          rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem fgProtocol_trace_soundness
    {s0 s1 : FgTraceState} {tr : List FgEffect}
    (hinit : fgProtocol.inv s0)
    (htr : AuthorizedTrace fgProtocol.toEffectSystem s0 tr s1) :
    fgInv s1 :=
  fgProtocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Positive Model + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathFactSeededOoppAndLcpCutRun",
            steps :=
              [ .call "mountFreshCut" [],
                .call "seedDefeatFencedFocalFacts" [],
                .call "applyGroundedEmptyThoughtClosure" [],
                .call "runFactSkeletonWaveHit" [],
                .call "mountLcpDeltaCut" [],
                .call "seedDefeatFencedFocalFacts" [],
                .call "runFactSkeletonWaveMiss" [],
                .call "runFactSkeletonWaveMiss" [],
                .expect (.conj
                  [ (v "mountedLen").eq (.int 2),
                    (v "lcpReused").eq (.int 1),
                    (v "gdnLiveSlots").eq (.int 2),
                    (v "cutIndexPasses").le (.int 1),
                    (v "circuitOpen").eq (.int 1),
                    (v "treeNodes").eq (.int 1),
                    (v "unverifiedSpliced").eq (.int 0),
                    (v "lcpMutatedErr").eq (.int 0),
                    (v "lcpDefeatedErr").eq (.int 0),
                    (v "thinkBypassErr").eq (.int 0),
                    (v "staleBypassErr").eq (.int 0),
                    (v "factFenceErr").eq (.int 0),
                    (v "treeBoundsErr").eq (.int 0),
                    (v "zeroUlpBypassErr").eq (.int 0),
                    (v "circuitIgnoreErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "fgLcpCutAndEmptyThoughtInv",
            expr := .conj
              [ (v "lcpReused").le (v "mountedLen"),
                (v "gdnLiveSlots").eq (v "mountedLen"),
                (v "cutIndexPasses").le (.int 1),
                ((v "enableThinking").eq (.int 1)).implies ((v "emptyThoughtDelta").eq (.int 0)),
                ((v "staleInCut").gt (.int 0)).implies ((v "emptyThoughtDelta").eq (.int 0)),
                ((v "cutAdmitted").eq (.int 0)).implies ((v "emptyThoughtDelta").eq (.int 0)) ] },
          { name := "fgFactTreeAndMaxwellCircuitInv",
            expr := .conj
              [ (v "treeNodes").ge (.int 1),
                (v "treeNodes").le (v "hwCap"),
                ((v "circuitOpen").eq (.int 1)).implies ((v "treeNodes").eq (.int 1)),
                ((v "missStreak").ge (.int 2)).implies ((v "circuitOpen").eq (.int 1)),
                (v "unverifiedSpliced").eq (.int 0) ] },
          { name := "zeroFgFaultsInv",
            expr := .conj
              [ (v "lcpMutatedErr").eq (.int 0),
                (v "lcpDefeatedErr").eq (.int 0),
                (v "thinkBypassErr").eq (.int 0),
                (v "staleBypassErr").eq (.int 0),
                (v "factFenceErr").eq (.int 0),
                (v "treeBoundsErr").eq (.int 0),
                (v "zeroUlpBypassErr").eq (.int 0),
                (v "circuitIgnoreErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "mountFreshCut",
            guards := [(v "unverifiedSpliced").eq (.int 0)],
            updates :=
              [ ("mountedLen", .int 1),
                ("lcpReused", .int 0),
                ("gdnLiveSlots", .int 1),
                ("cutAdmitted", .int 1),
                ("staleInCut", .int 0),
                ("emptyThoughtDelta", .int 0),
                ("cutIndexPasses", .int 1),
                ("treeNodes", .int 1),
                ("missStreak", .int 0),
                ("circuitOpen", .int 0) ] },
          { name := "mountLcpDeltaCut",
            guards :=
              [ (v "mountedLen").ge (.int 1),
                (v "mountedLen").lt (.int 4),
                (v "cutAdmitted").eq (.int 1),
                (v "staleInCut").eq (.int 0) ],
            updates :=
              [ ("lcpReused", v "mountedLen"),
                ("mountedLen", (v "mountedLen").add (.int 1)),
                ("gdnLiveSlots", (v "mountedLen").add (.int 1)),
                ("cutIndexPasses", .int 1),
                ("emptyThoughtDelta", .int 0),
                ("treeNodes", .int 1),
                ("missStreak", .int 0),
                ("circuitOpen", .int 0) ] },
          { name := "toggleEnableThinking",
            guards := [(v "unverifiedSpliced").eq (.int 0)],
            updates :=
              [ ("enableThinking",
                  .ite ((v "enableThinking").eq (.int 0)) (.int 1) (.int 0)),
                ("emptyThoughtDelta", .int 0) ] },
          { name := "applyGroundedEmptyThoughtClosure",
            guards :=
              [ (v "cutAdmitted").eq (.int 1),
                (v "staleInCut").eq (.int 0),
                (v "enableThinking").eq (.int 0) ],
            updates :=
              [ ("emptyThoughtDelta", .int 3) ] },
          { name := "seedDefeatFencedFocalFacts",
            guards :=
              [ (v "cutAdmitted").eq (.int 1),
                (v "staleInCut").eq (.int 0) ],
            updates :=
              [ ("focalFactsIndexed", .int 4),
                ("cutIndexPasses", .int 1) ] },
          { name := "runFactSkeletonWaveHit",
            guards :=
              [ (v "circuitOpen").eq (.int 0),
                (v "focalFactsIndexed").ge (.int 1),
                (v "hwCap").ge (.int 8) ],
            updates :=
              [ ("treeNodes", .int 8),
                ("missStreak", .int 0),
                ("circuitOpen", .int 0) ] },
          { name := "runFactSkeletonWaveMiss",
            guards :=
              [ (v "circuitOpen").eq (.int 0),
                (v "hwCap").ge (.int 4) ],
            updates :=
              [ ("missStreak", (v "missStreak").add (.int 1)),
                ("circuitOpen",
                  .ite (((v "missStreak").add (.int 1)).ge (.int 2)) (.int 1) (.int 0)),
                ("treeNodes",
                  .ite (((v "missStreak").add (.int 1)).ge (.int 2)) (.int 1) (.int 4)) ] },
          { name := "resetOnDefeatOrReload",
            guards := [(v "unverifiedSpliced").eq (.int 0)],
            updates :=
              [ ("mountedLen", .int 0),
                ("lcpReused", .int 0),
                ("gdnLiveSlots", .int 0),
                ("cutAdmitted", .int 0),
                ("staleInCut", .int 0),
                ("emptyThoughtDelta", .int 0),
                ("focalFactsIndexed", .int 0),
                ("cutIndexPasses", .int 0),
                ("treeNodes", .int 1),
                ("missStreak", .int 0),
                ("circuitOpen", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "mountedLen",        ty := .int, init := .int 0 },
          { name := "lcpReused",         ty := .int, init := .int 0 },
          { name := "gdnLiveSlots",      ty := .int, init := .int 0 },
          { name := "cutAdmitted",       ty := .int, init := .int 0 },
          { name := "staleInCut",        ty := .int, init := .int 0 },
          { name := "enableThinking",    ty := .int, init := .int 0 },
          { name := "emptyThoughtDelta", ty := .int, init := .int 0 },
          { name := "focalFactsIndexed", ty := .int, init := .int 0 },
          { name := "cutIndexPasses",    ty := .int, init := .int 0 },
          { name := "hwCap",             ty := .int, init := .int 8 },
          { name := "treeNodes",         ty := .int, init := .int 1 },
          { name := "missStreak",        ty := .int, init := .int 0 },
          { name := "circuitOpen",       ty := .int, init := .int 0 },
          { name := "unverifiedSpliced", ty := .int, init := .int 0 },
          { name := "lcpMutatedErr",     ty := .int, init := .int 0 },
          { name := "lcpDefeatedErr",    ty := .int, init := .int 0 },
          { name := "thinkBypassErr",    ty := .int, init := .int 0 },
          { name := "staleBypassErr",    ty := .int, init := .int 0 },
          { name := "factFenceErr",      ty := .int, init := .int 0 },
          { name := "treeBoundsErr",     ty := .int, init := .int 0 },
          { name := "zeroUlpBypassErr",  ty := .int, init := .int 0 },
          { name := "circuitIgnoreErr",  ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_fact_seeded_oopp_and_lcp_cut_spec")

private def mkNegMutant (modName actionName : String) (updates : List (String × QntExpr)) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [.bool true],
          updates := updates } ]

def neg1LcpMutatedDigest : QntSpec :=
  mkNegMutant "neg1_lcp_reuses_mutated_digest_section" "bugLcpReuseMutatedDigest"
    [ ("lcpMutatedErr", .int 1) ]

def neg2LcpDefeatedSection : QntSpec :=
  mkNegMutant "neg2_lcp_reuses_defeated_or_shadowed_section" "bugLcpReuseDefeatedSection"
    [ ("lcpDefeatedErr", .int 1) ]

def neg3ThinkBypassWhenEnabled : QntSpec :=
  mkNegMutant "neg3_empty_thought_bypass_when_thinking_enabled" "bugBypassWhileThinkingEnabled"
    [ ("enableThinking", .int 1), ("emptyThoughtDelta", .int 3), ("thinkBypassErr", .int 1) ]

def neg4StaleCutThinkBypass : QntSpec :=
  mkNegMutant "neg4_empty_thought_bypass_with_stale_cut" "bugBypassWithStaleCut"
    [ ("staleInCut", .int 1), ("emptyThoughtDelta", .int 3), ("staleBypassErr", .int 1) ]

def neg5DefeatedFactAdmitted : QntSpec :=
  mkNegMutant "neg5_defeated_or_foreign_fact_admitted_to_skeleton" "bugAdmitDefeatedOrForeignFact"
    [ ("factFenceErr", .int 1) ]

def neg6TreeExceedsHwCap : QntSpec :=
  mkNegMutant "neg6_fact_tree_exceeds_hw_cap_or_invalid_parent" "bugTreeExceedsHwCap"
    [ ("treeNodes", (v "hwCap").add (.int 1)), ("treeBoundsErr", .int 1) ]

def neg7UnverifiedSplice : QntSpec :=
  mkNegMutant "neg7_unverified_fact_draft_spliced_without_target_match" "bugSpliceUnverifiedDraft"
    [ ("unverifiedSpliced", .int 1), ("zeroUlpBypassErr", .int 1) ]

def neg8CircuitIgnored : QntSpec :=
  mkNegMutant "neg8_fact_skeleton_ignores_maxwell_circuit_breaker" "bugIgnoreMaxwellCircuit"
    [ ("circuitOpen", .int 1), ("treeNodes", .int 8), ("circuitIgnoreErr", .int 1) ]

theorem neg1_preserves_oracle :
    neg1LcpMutatedDigest.vars = positiveSpec.vars ∧
    neg1LcpMutatedDigest.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2LcpDefeatedSection.vars = positiveSpec.vars ∧
    neg2LcpDefeatedSection.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3ThinkBypassWhenEnabled.vars = positiveSpec.vars ∧
    neg3ThinkBypassWhenEnabled.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4StaleCutThinkBypass.vars = positiveSpec.vars ∧
    neg4StaleCutThinkBypass.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5DefeatedFactAdmitted.vars = positiveSpec.vars ∧
    neg5DefeatedFactAdmitted.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6TreeExceedsHwCap.vars = positiveSpec.vars ∧
    neg6TreeExceedsHwCap.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7UnverifiedSplice.vars = positiveSpec.vars ∧
    neg7UnverifiedSplice.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg8_preserves_oracle :
    neg8CircuitIgnored.vars = positiveSpec.vars ∧
    neg8CircuitIgnored.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_fact_seeded_oopp_and_lcp_cut_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsFactSeededOoppAndLcpCutSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1LcpMutatedDigest,
      neg2LcpDefeatedSection,
      neg3ThinkBypassWhenEnabled,
      neg4StaleCutThinkBypass,
      neg5DefeatedFactAdmitted,
      neg6TreeExceedsHwCap,
      neg7UnverifiedSplice,
      neg8CircuitIgnored ]
  deltaBase := some "ics_fact_seeded_oopp_and_lcp_cut_base"

end Kontinuum.QuintProjection.IcsFactSeededOoppAndLcpCut
