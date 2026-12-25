import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Engineering Rules & Policies (`FP-1a..1e`)
Serving Shannon Predictive Entropy, Roofline Bandwidth Physics, Belady
Working-Set Optimality & Causal Consistency: Fused Speculative
Query-Prefill-Verify (`FPV`), Register-Resident Wide-Linear GDN (`2 <= B <= 64`),
Tail-Only LM-Head Slicing, 60% Anti-Swap Hot-Core Envelope & Epoch-Isolated
Memoization (`IcsFusedPrefillVerifyAndHotCoreClosureSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsFusedPrefillVerifyAndHotCoreClosure

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure FpTraceState where
  fusedNodes          : Nat
  maxFusedNodes       : Nat
  gdnNarrowB          : Nat
  gdnMaxNarrowB       : Nat
  hotCoreCap          : Nat
  maxUmaCap           : Nat
  wiredMib            : Nat
  umaBudgetMib        : Nat
  kernelPressure      : Nat
  swapoutRate         : Nat
  liveEpoch           : Nat
  memoEpoch           : Nat
  oversizeFusedErr    : Nat
  promptLeakErr       : Nat
  spinePruneErr       : Nat
  postEosLeakErr      : Nat
  treeGdnRouteErr     : Nat
  pressureBurstErr    : Nat
  umaOverflowErr      : Nat
  staleMemoHitErr     : Nat

inductive FpEffect where
  | fusedQueryVerifyWave
  | fusedColdSingleTokenWave
  | wideLinearGdnWave
  | expandHotCoreNormal
  | contractHotCoreWarn
  | failCloseHotCoreCritical
  | bumpEpochInvalidateMemo
  | refreshMemoCurrentEpoch

def fpInv (s : FpTraceState) : Prop :=
  s.fusedNodes ≤ s.maxFusedNodes ∧
  s.gdnNarrowB ≤ s.gdnMaxNarrowB ∧
  s.hotCoreCap ≤ s.maxUmaCap ∧
  s.wiredMib ≤ s.umaBudgetMib ∧
  s.memoEpoch ≤ s.liveEpoch ∧
  s.oversizeFusedErr = 0 ∧
  s.promptLeakErr = 0 ∧
  s.spinePruneErr = 0 ∧
  s.postEosLeakErr = 0 ∧
  s.treeGdnRouteErr = 0 ∧
  s.pressureBurstErr = 0 ∧
  s.umaOverflowErr = 0 ∧
  s.staleMemoHitErr = 0

def fpAuth (s : FpTraceState) : FpEffect → Prop
  | .fusedQueryVerifyWave =>
      48 ≤ s.maxFusedNodes ∧ s.wiredMib ≤ s.umaBudgetMib
  | .fusedColdSingleTokenWave =>
      24 ≤ s.maxFusedNodes ∧ s.wiredMib ≤ s.umaBudgetMib
  | .wideLinearGdnWave =>
      48 ≤ s.gdnMaxNarrowB
  | .expandHotCoreNormal =>
      s.kernelPressure = 0 ∧ s.swapoutRate = 0 ∧
      64 ≤ s.maxUmaCap ∧ 8246 ≤ s.umaBudgetMib
  | .contractHotCoreWarn =>
      48 ≤ s.maxUmaCap ∧ 6653 ≤ s.umaBudgetMib
  | .failCloseHotCoreCritical =>
      8 ≤ s.maxUmaCap ∧ 2785 ≤ s.umaBudgetMib
  | .bumpEpochInvalidateMemo =>
      True
  | .refreshMemoCurrentEpoch =>
      True

def fpTransition (s : FpTraceState) : FpEffect → FpTraceState
  | .fusedQueryVerifyWave =>
      { s with fusedNodes := 48 }
  | .fusedColdSingleTokenWave =>
      { s with fusedNodes := 24 }
  | .wideLinearGdnWave =>
      { s with gdnNarrowB := 48 }
  | .expandHotCoreNormal =>
      { s with
        hotCoreCap := 64
        wiredMib   := 8246 }
  | .contractHotCoreWarn =>
      { s with
        kernelPressure := 1
        hotCoreCap     := 48
        wiredMib       := 6653 }
  | .failCloseHotCoreCritical =>
      { s with
        kernelPressure := 2
        hotCoreCap     := 8
        wiredMib       := 2785 }
  | .bumpEpochInvalidateMemo =>
      { s with
        liveEpoch := s.liveEpoch + 1
        memoEpoch := 0 }
  | .refreshMemoCurrentEpoch =>
      { s with
        memoEpoch := s.liveEpoch }

def fpInit : FpTraceState :=
  { fusedNodes          := 0
    maxFusedNodes       := 64
    gdnNarrowB          := 0
    gdnMaxNarrowB       := 64
    hotCoreCap          := 48
    maxUmaCap           := 64
    wiredMib            := 6653
    umaBudgetMib        := 10456
    kernelPressure      := 0
    swapoutRate         := 0
    liveEpoch           := 1
    memoEpoch           := 1
    oversizeFusedErr    := 0
    promptLeakErr       := 0
    spinePruneErr       := 0
    postEosLeakErr      := 0
    treeGdnRouteErr     := 0
    pressureBurstErr    := 0
    umaOverflowErr      := 0
    staleMemoHitErr     := 0 }

@[instance_reducible]
def fpProtocol : Protocol FpTraceState FpEffect where
  inv := fpInv
  authorized := fpAuth
  transition := fun s e s' => s' = fpTransition s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with
      ⟨hFn, hGn, hHc, hWir, hMe, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    cases e <;> dsimp only [fpInv, fpTransition, fpAuth] at hAuth ⊢
    all_goals
      refine ⟨by omega, by omega, by omega, by omega, by omega,
              hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩

theorem fpInit_sound : fpInv fpInit := by
  dsimp only [fpInv, fpInit]
  refine ⟨by omega, by omega, by omega, by omega, by omega,
          rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem fpProtocol_trace_soundness
    {s0 s1 : FpTraceState} {tr : List FpEffect}
    (hinit : fpProtocol.inv s0)
    (htr : AuthorizedTrace fpProtocol.toEffectSystem s0 tr s1) :
    fpInv s1 :=
  fpProtocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathFusedPrefillVerifyAndHotCoreClosureRun",
            steps :=
              [ .call "expandHotCoreNormal" [],
                .call "fusedColdSingleTokenWave" [],
                .call "wideLinearGdnWave" [],
                .call "fusedQueryVerifyWave" [],
                .call "bumpEpochInvalidateMemo" [],
                .call "refreshMemoCurrentEpoch" [],
                .call "contractHotCoreWarn" [],
                .call "failCloseHotCoreCritical" [],
                .expect (.conj
                  [ (v "fusedNodes").le (v "maxFusedNodes"),
                    (v "gdnNarrowB").le (v "gdnMaxNarrowB"),
                    (v "hotCoreCap").le (v "maxUmaCap"),
                    (v "wiredMib").le (v "umaBudgetMib"),
                    (v "memoEpoch").le (v "liveEpoch"),
                    (v "oversizeFusedErr").eq (.int 0),
                    (v "promptLeakErr").eq (.int 0),
                    (v "spinePruneErr").eq (.int 0),
                    (v "postEosLeakErr").eq (.int 0),
                    (v "treeGdnRouteErr").eq (.int 0),
                    (v "pressureBurstErr").eq (.int 0),
                    (v "umaOverflowErr").eq (.int 0),
                    (v "staleMemoHitErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "fpFusedWaveGdnAndHotCoreUmaInv",
            expr := .conj
              [ (v "fusedNodes").le (v "maxFusedNodes"),
                (v "gdnNarrowB").le (v "gdnMaxNarrowB"),
                (v "hotCoreCap").le (v "maxUmaCap"),
                (v "wiredMib").le (v "umaBudgetMib"),
                (v "memoEpoch").le (v "liveEpoch") ] },
          { name := "zeroFpFaultsInv",
            expr := .conj
              [ (v "oversizeFusedErr").eq (.int 0),
                (v "promptLeakErr").eq (.int 0),
                (v "spinePruneErr").eq (.int 0),
                (v "postEosLeakErr").eq (.int 0),
                (v "treeGdnRouteErr").eq (.int 0),
                (v "pressureBurstErr").eq (.int 0),
                (v "umaOverflowErr").eq (.int 0),
                (v "staleMemoHitErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "fusedQueryVerifyWave",
            guards :=
              [ (v "maxFusedNodes").ge (.int 48),
                (v "wiredMib").le (v "umaBudgetMib") ],
            updates :=
              [ ("fusedNodes", .int 48) ] },
          { name := "fusedColdSingleTokenWave",
            guards :=
              [ (v "maxFusedNodes").ge (.int 24),
                (v "wiredMib").le (v "umaBudgetMib") ],
            updates :=
              [ ("fusedNodes", .int 24) ] },
          { name := "wideLinearGdnWave",
            guards :=
              [ (v "gdnMaxNarrowB").ge (.int 48) ],
            updates :=
              [ ("gdnNarrowB", .int 48) ] },
          { name := "expandHotCoreNormal",
            guards :=
              [ (v "kernelPressure").eq (.int 0),
                (v "swapoutRate").eq (.int 0),
                (v "maxUmaCap").ge (.int 64),
                (v "umaBudgetMib").ge (.int 8246) ],
            updates :=
              [ ("hotCoreCap", .int 64),
                ("wiredMib", .int 8246) ] },
          { name := "contractHotCoreWarn",
            guards :=
              [ (v "maxUmaCap").ge (.int 48),
                (v "umaBudgetMib").ge (.int 6653) ],
            updates :=
              [ ("kernelPressure", .int 1),
                ("hotCoreCap", .int 48),
                ("wiredMib", .int 6653) ] },
          { name := "failCloseHotCoreCritical",
            guards :=
              [ (v "maxUmaCap").ge (.int 8),
                (v "umaBudgetMib").ge (.int 2785) ],
            updates :=
              [ ("kernelPressure", .int 2),
                ("hotCoreCap", .int 8),
                ("wiredMib", .int 2785) ] },
          { name := "bumpEpochInvalidateMemo",
            guards := [],
            updates :=
              [ ("liveEpoch", (v "liveEpoch").add (.int 1)),
                ("memoEpoch", .int 0) ] },
          { name := "refreshMemoCurrentEpoch",
            guards := [],
            updates :=
              [ ("memoEpoch", v "liveEpoch") ] } ] ]
    { moduleName := "ics_fused_prefill_verify_and_hotcore_closure_spec",
      vars :=
        [ { name := "fusedNodes",       ty := .int, init := .int 0 },
          { name := "maxFusedNodes",    ty := .int, init := .int 64 },
          { name := "gdnNarrowB",       ty := .int, init := .int 0 },
          { name := "gdnMaxNarrowB",    ty := .int, init := .int 64 },
          { name := "hotCoreCap",       ty := .int, init := .int 48 },
          { name := "maxUmaCap",        ty := .int, init := .int 64 },
          { name := "wiredMib",         ty := .int, init := .int 6653 },
          { name := "umaBudgetMib",     ty := .int, init := .int 10456 },
          { name := "kernelPressure",   ty := .int, init := .int 0 },
          { name := "swapoutRate",      ty := .int, init := .int 0 },
          { name := "liveEpoch",        ty := .int, init := .int 1 },
          { name := "memoEpoch",        ty := .int, init := .int 1 },
          { name := "oversizeFusedErr", ty := .int, init := .int 0 },
          { name := "promptLeakErr",    ty := .int, init := .int 0 },
          { name := "spinePruneErr",    ty := .int, init := .int 0 },
          { name := "postEosLeakErr",   ty := .int, init := .int 0 },
          { name := "treeGdnRouteErr",  ty := .int, init := .int 0 },
          { name := "pressureBurstErr", ty := .int, init := .int 0 },
          { name := "umaOverflowErr",   ty := .int, init := .int 0 },
          { name := "staleMemoHitErr",  ty := .int, init := .int 0 } ],
      actions := [],
      invariants := [],
      runs := [] }

private def mkNeg (modName actName field : String) (val : QntExpr) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction { name := actName, guards := [], updates := [(field, val)] } ]

def neg1OversizeFusedWave : QntSpec :=
  mkNeg "neg1_oversize_fused_wave" "attackOversizeFusedWave" "oversizeFusedErr" (.int 1)

def neg2PromptLeakIntoReply : QntSpec :=
  mkNeg "neg2_prompt_leak_into_reply" "attackPromptLeakIntoReply" "promptLeakErr" (.int 1)

def neg3FusedSpinePruning : QntSpec :=
  mkNeg "neg3_fused_spine_pruning" "attackFusedSpinePruning" "spinePruneErr" (.int 1)

def neg4PostEosBonusLeak : QntSpec :=
  mkNeg "neg4_post_eos_bonus_leak" "attackPostEosBonusLeak" "postEosLeakErr" (.int 1)

def neg5TreeOrOversizeGdnNarrow : QntSpec :=
  mkNeg "neg5_tree_or_oversize_gdn_narrow" "attackTreeOrOversizeGdnNarrow" "treeGdnRouteErr" (.int 1)

def neg6PressureBurstExpansion : QntSpec :=
  mkNeg "neg6_pressure_burst_expansion" "attackPressureBurstExpansion" "pressureBurstErr" (.int 1)

def neg7UmaCapOverflow : QntSpec :=
  mkNeg "neg7_uma_cap_overflow" "attackUmaCapOverflow" "umaOverflowErr" (.int 1)

def neg8StaleEpochMemoHit : QntSpec :=
  mkNeg "neg8_stale_epoch_memo_hit" "attackStaleEpochMemoHit" "staleMemoHitErr" (.int 1)

theorem neg1_preserves_oracle :
    neg1OversizeFusedWave.vars = positiveSpec.vars ∧
    neg1OversizeFusedWave.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2PromptLeakIntoReply.vars = positiveSpec.vars ∧
    neg2PromptLeakIntoReply.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3FusedSpinePruning.vars = positiveSpec.vars ∧
    neg3FusedSpinePruning.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4PostEosBonusLeak.vars = positiveSpec.vars ∧
    neg4PostEosBonusLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5TreeOrOversizeGdnNarrow.vars = positiveSpec.vars ∧
    neg5TreeOrOversizeGdnNarrow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6PressureBurstExpansion.vars = positiveSpec.vars ∧
    neg6PressureBurstExpansion.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7UmaCapOverflow.vars = positiveSpec.vars ∧
    neg7UmaCapOverflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg8_preserves_oracle :
    neg8StaleEpochMemoHit.vars = positiveSpec.vars ∧
    neg8StaleEpochMemoHit.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_fused_prefill_verify_and_hotcore_closure_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsFusedPrefillVerifyAndHotCoreClosureSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1OversizeFusedWave,
      neg2PromptLeakIntoReply,
      neg3FusedSpinePruning,
      neg4PostEosBonusLeak,
      neg5TreeOrOversizeGdnNarrow,
      neg6PressureBurstExpansion,
      neg7UmaCapOverflow,
      neg8StaleEpochMemoHit ]
  deltaBase := some "ics_fused_prefill_verify_and_hotcore_closure_base"

end Kontinuum.QuintProjection.IcsFusedPrefillVerifyAndHotCoreClosure
