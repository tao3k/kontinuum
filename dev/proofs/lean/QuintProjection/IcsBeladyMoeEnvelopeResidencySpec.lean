import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 36:
Belady-Safe UMA Working-Set Envelope, Zero-Eviction Two-Tier Pinned Hot-Core /
Pre-Wired Transient Staging Ring & Prefill/Decode Envelope Co-Routing
(`IcsBeladyMoeEnvelopeResidencySpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsBeladyMoeEnvelopeResidency

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure BeTraceState where
  envCap                 : Nat
  safeBudgetCap          : Nat
  liveHotSlots           : Nat
  stageCap               : Nat
  stageSlotsUsed         : Nat
  submitEpoch            : Nat
  completedEpoch         : Nat
  lastStageGpuEpoch      : Nat
  pressureCritical       : Nat
  swapoutRate            : Nat
  hotCoreEvictErr        : Nat
  stagingWarRaceErr      : Nat
  dynamicStagingAllocErr : Nat
  zeroUlpDropErr         : Nat
  top1DroppedErr         : Nat
  spinePrunedErr         : Nat
  budgetOverflowErr      : Nat
  prefetchEvictErr       : Nat

inductive BeEffect where
  | fillFreeHotCore
  | stageTransientColdWave
  | promoteHysteresisQuiesced
  | warmPrefillCoroutedWave
  | speculativeVerifySpineExact
  | zeroUlpExactPrefill
  | corouterPrefetchAdvise
  | completeGpuEpoch
  | enterPressureClamp

def beInv (s : BeTraceState) : Prop :=
  s.envCap ≤ s.safeBudgetCap ∧
  s.liveHotSlots ≤ s.envCap ∧
  s.stageSlotsUsed ≤ s.stageCap ∧
  s.completedEpoch ≤ s.submitEpoch ∧
  s.lastStageGpuEpoch ≤ s.submitEpoch ∧
  (s.pressureCritical = 1 ∨ s.swapoutRate > 0 → s.envCap ≤ 8) ∧
  s.hotCoreEvictErr = 0 ∧
  s.stagingWarRaceErr = 0 ∧
  s.dynamicStagingAllocErr = 0 ∧
  s.zeroUlpDropErr = 0 ∧
  s.top1DroppedErr = 0 ∧
  s.spinePrunedErr = 0 ∧
  s.budgetOverflowErr = 0 ∧
  s.prefetchEvictErr = 0

def beAuth (s : BeTraceState) : BeEffect → Prop
  | .fillFreeHotCore =>
      s.liveHotSlots < s.envCap
  | .stageTransientColdWave =>
      s.lastStageGpuEpoch ≤ s.completedEpoch ∧ s.stageCap ≥ 1
  | .promoteHysteresisQuiesced =>
      s.liveHotSlots = s.envCap ∧ s.lastStageGpuEpoch ≤ s.completedEpoch
  | .warmPrefillCoroutedWave =>
      s.liveHotSlots * 4 ≥ s.envCap * 3 ∧ s.lastStageGpuEpoch ≤ s.completedEpoch ∧ s.stageCap ≥ 1
  | .speculativeVerifySpineExact =>
      s.lastStageGpuEpoch ≤ s.completedEpoch ∧ s.stageCap ≥ 1
  | .zeroUlpExactPrefill =>
      s.lastStageGpuEpoch ≤ s.completedEpoch ∧ s.stageCap ≥ 1
  | .corouterPrefetchAdvise =>
      s.prefetchEvictErr = 0
  | .completeGpuEpoch =>
      s.completedEpoch < s.submitEpoch
  | .enterPressureClamp =>
      True

def beTransition (s : BeTraceState) : BeEffect → BeTraceState
  | .fillFreeHotCore =>
      { s with
          liveHotSlots := s.liveHotSlots + 1
          submitEpoch := s.submitEpoch + 1 }
  | .stageTransientColdWave =>
      { s with
          stageSlotsUsed := if s.stageCap ≤ 4 then s.stageCap else 4
          submitEpoch := s.submitEpoch + 1
          lastStageGpuEpoch := s.submitEpoch + 1 }
  | .promoteHysteresisQuiesced =>
      { s with
          submitEpoch := s.submitEpoch + 1 }
  | .warmPrefillCoroutedWave =>
      { s with
          stageSlotsUsed := if s.stageCap ≤ 6 then s.stageCap else 6
          submitEpoch := s.submitEpoch + 1
          lastStageGpuEpoch := s.submitEpoch + 1 }
  | .speculativeVerifySpineExact =>
      { s with
          stageSlotsUsed := if s.stageCap ≤ 4 then s.stageCap else 4
          submitEpoch := s.submitEpoch + 1
          lastStageGpuEpoch := s.submitEpoch + 1 }
  | .zeroUlpExactPrefill =>
      { s with
          stageSlotsUsed := if s.stageCap ≤ 8 then s.stageCap else 8
          submitEpoch := s.submitEpoch + 1
          lastStageGpuEpoch := s.submitEpoch + 1 }
  | .corouterPrefetchAdvise =>
      s
  | .completeGpuEpoch =>
      { s with
          completedEpoch := s.submitEpoch }
  | .enterPressureClamp =>
      let newCap := if s.envCap ≤ 8 then s.envCap else 8
      { s with
          pressureCritical := 1
          envCap := newCap
          liveHotSlots := if s.liveHotSlots ≤ newCap then s.liveHotSlots else newCap }

def beInit : BeTraceState :=
  { envCap                 := 48
    safeBudgetCap          := 48
    liveHotSlots           := 0
    stageCap               := 16
    stageSlotsUsed         := 0
    submitEpoch            := 0
    completedEpoch         := 0
    lastStageGpuEpoch      := 0
    pressureCritical       := 0
    swapoutRate            := 0
    hotCoreEvictErr        := 0
    stagingWarRaceErr      := 0
    dynamicStagingAllocErr := 0
    zeroUlpDropErr         := 0
    top1DroppedErr         := 0
    spinePrunedErr         := 0
    budgetOverflowErr      := 0
    prefetchEvictErr       := 0 }

@[instance_reducible]
def beProtocol : Protocol BeTraceState BeEffect where
  inv := beInv
  authorized := beAuth
  transition := fun s e s' => s' = beTransition s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with
      ⟨hCap, hLive, hStg, hCmp, hLsg, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    cases e <;> dsimp only [beInv, beTransition, beAuth] at hAuth ⊢
    all_goals
      refine ⟨by repeat (first | split | omega),
              by repeat (first | split | omega),
              by repeat (first | split | omega),
              by omega, by omega,
              by intro _; repeat (first | split | omega),
              hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩

theorem beInit_sound : beInv beInit := by
  dsimp only [beInv, beInit]
  refine ⟨by omega, by omega, by omega, by omega, by omega, by intro h; omega,
          rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem beProtocol_trace_soundness
    {s0 s1 : BeTraceState} {tr : List BeEffect}
    (hinit : beProtocol.inv s0)
    (htr : AuthorizedTrace beProtocol.toEffectSystem s0 tr s1) :
    beInv s1 :=
  beProtocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathBeladyMoeEnvelopeResidencyRun",
            steps :=
              [ .call "fillFreeHotCore" [],
                .call "completeGpuEpoch" [],
                .call "stageTransientColdWave" [],
                .call "completeGpuEpoch" [],
                .call "speculativeVerifySpineExact" [],
                .call "completeGpuEpoch" [],
                .call "zeroUlpExactPrefill" [],
                .call "completeGpuEpoch" [],
                .call "enterPressureClamp" [],
                .expect (.conj
                  [ (v "envCap").le (v "safeBudgetCap"),
                    (v "envCap").le (.int 8),
                    (v "liveHotSlots").le (v "envCap"),
                    (v "stageSlotsUsed").le (v "stageCap"),
                    (v "completedEpoch").eq (v "submitEpoch"),
                    (v "hotCoreEvictErr").eq (.int 0),
                    (v "stagingWarRaceErr").eq (.int 0),
                    (v "dynamicStagingAllocErr").eq (.int 0),
                    (v "zeroUlpDropErr").eq (.int 0),
                    (v "top1DroppedErr").eq (.int 0),
                    (v "spinePrunedErr").eq (.int 0),
                    (v "budgetOverflowErr").eq (.int 0),
                    (v "prefetchEvictErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "beEnvelopeBudgetAndPressureInv",
            expr := .conj
              [ (v "envCap").le (v "safeBudgetCap"),
                (v "liveHotSlots").le (v "envCap"),
                (v "stageSlotsUsed").le (v "stageCap"),
                (QntExpr.disj [(v "pressureCritical").eq (.int 1), (v "swapoutRate").gt (.int 0)]).implies
                  ((v "envCap").le (.int 8)) ] },
          { name := "beEpochQuiescenceInv",
            expr := .conj
              [ (v "completedEpoch").le (v "submitEpoch"),
                (v "lastStageGpuEpoch").le (v "submitEpoch") ] },
          { name := "zeroBeFaultsInv",
            expr := .conj
              [ (v "hotCoreEvictErr").eq (.int 0),
                (v "stagingWarRaceErr").eq (.int 0),
                (v "dynamicStagingAllocErr").eq (.int 0),
                (v "zeroUlpDropErr").eq (.int 0),
                (v "top1DroppedErr").eq (.int 0),
                (v "spinePrunedErr").eq (.int 0),
                (v "budgetOverflowErr").eq (.int 0),
                (v "prefetchEvictErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "fillFreeHotCore",
            guards := [(v "liveHotSlots").lt (v "envCap")],
            updates :=
              [ ("liveHotSlots", (v "liveHotSlots").add (.int 1)),
                ("submitEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "stageTransientColdWave",
            guards :=
              [ (v "lastStageGpuEpoch").le (v "completedEpoch"),
                (v "stageCap").ge (.int 4) ],
            updates :=
              [ ("stageSlotsUsed", .int 4),
                ("submitEpoch", (v "submitEpoch").add (.int 1)),
                ("lastStageGpuEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "promoteHysteresisQuiesced",
            guards :=
              [ (v "liveHotSlots").eq (v "envCap"),
                (v "lastStageGpuEpoch").le (v "completedEpoch") ],
            updates :=
              [ ("submitEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "warmPrefillCoroutedWave",
            guards :=
              [ ((v "liveHotSlots").mul (.int 4)).ge ((v "envCap").mul (.int 3)),
                (v "lastStageGpuEpoch").le (v "completedEpoch"),
                (v "stageCap").ge (.int 6) ],
            updates :=
              [ ("stageSlotsUsed", .int 6),
                ("submitEpoch", (v "submitEpoch").add (.int 1)),
                ("lastStageGpuEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "speculativeVerifySpineExact",
            guards :=
              [ (v "lastStageGpuEpoch").le (v "completedEpoch"),
                (v "stageCap").ge (.int 4) ],
            updates :=
              [ ("stageSlotsUsed", .int 4),
                ("submitEpoch", (v "submitEpoch").add (.int 1)),
                ("lastStageGpuEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "zeroUlpExactPrefill",
            guards :=
              [ (v "lastStageGpuEpoch").le (v "completedEpoch"),
                (v "stageCap").ge (.int 8) ],
            updates :=
              [ ("stageSlotsUsed", .int 8),
                ("submitEpoch", (v "submitEpoch").add (.int 1)),
                ("lastStageGpuEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "completeGpuEpoch",
            guards := [(v "completedEpoch").lt (v "submitEpoch")],
            updates :=
              [ ("completedEpoch", v "submitEpoch") ] },
          { name := "enterPressureClamp",
            guards := [(v "pressureCritical").eq (.int 0)],
            updates :=
              [ ("pressureCritical", .int 1),
                ("envCap", .int 8),
                ("liveHotSlots",
                  .ite ((v "liveHotSlots").le (.int 8)) (v "liveHotSlots") (.int 8)) ] } ],
      QntSpec.addVars
        [ { name := "envCap",                 ty := .int, init := .int 48 },
          { name := "safeBudgetCap",          ty := .int, init := .int 48 },
          { name := "liveHotSlots",           ty := .int, init := .int 0 },
          { name := "stageCap",               ty := .int, init := .int 16 },
          { name := "stageSlotsUsed",         ty := .int, init := .int 0 },
          { name := "submitEpoch",            ty := .int, init := .int 0 },
          { name := "completedEpoch",         ty := .int, init := .int 0 },
          { name := "lastStageGpuEpoch",      ty := .int, init := .int 0 },
          { name := "pressureCritical",       ty := .int, init := .int 0 },
          { name := "swapoutRate",            ty := .int, init := .int 0 },
          { name := "hotCoreEvictErr",        ty := .int, init := .int 0 },
          { name := "stagingWarRaceErr",      ty := .int, init := .int 0 },
          { name := "dynamicStagingAllocErr", ty := .int, init := .int 0 },
          { name := "zeroUlpDropErr",         ty := .int, init := .int 0 },
          { name := "top1DroppedErr",         ty := .int, init := .int 0 },
          { name := "spinePrunedErr",         ty := .int, init := .int 0 },
          { name := "budgetOverflowErr",      ty := .int, init := .int 0 },
          { name := "prefetchEvictErr",       ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_belady_moe_envelope_residency_spec")

private def mkNegMutant (modName actionName : String) (updates : List (String × QntExpr)) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [.bool true],
          updates := updates } ]

def neg1EnvelopeExceedsBudget : QntSpec :=
  mkNegMutant "neg1_envelope_cap_exceeds_um2a_antiswap_budget" "bugEnvelopeExceedsBudget"
    [ ("envCap", (v "safeBudgetCap").add (.int 10)), ("budgetOverflowErr", .int 1) ]

def neg2ExpandUnderSwapPressure : QntSpec :=
  mkNegMutant "neg2_expand_envelope_under_active_swapout" "bugExpandUnderSwapPressure"
    [ ("swapoutRate", .int 12), ("envCap", .int 30) ]

def neg3SingleColdEvictsHotCore : QntSpec :=
  mkNegMutant "neg3_single_use_cold_miss_evicts_pinned_hot_core" "bugSingleColdEvictsHotCore"
    [ ("hotCoreEvictErr", .int 1) ]

def neg4StagingWarRace : QntSpec :=
  mkNegMutant "neg4_staging_ring_overwritten_before_gpu_quiescence" "bugStagingWarRace"
    [ ("stagingWarRaceErr", .int 1) ]

def neg5ZeroUlpDropsPrefill : QntSpec :=
  mkNegMutant "neg5_zero_ulp_exact_cert_drops_prefill_expert" "bugZeroUlpDropsPrefill"
    [ ("zeroUlpDropErr", .int 1) ]

def neg6PrefillDropsTop1Needle : QntSpec :=
  mkNegMutant "neg6_prefill_corouting_drops_top1_dominant_expert" "bugPrefillDropsTop1Needle"
    [ ("top1DroppedErr", .int 1) ]

def neg7SpeculativeSpinePruned : QntSpec :=
  mkNegMutant "neg7_speculative_verify_spine_row_pruned" "bugSpeculativeSpinePruned"
    [ ("spinePrunedErr", .int 1) ]

def neg8PrefetchEvictsHotCore : QntSpec :=
  mkNegMutant "neg8_corouter_prefetch_evicts_pinned_hot_core" "bugPrefetchEvictsHotCore"
    [ ("prefetchEvictErr", .int 1) ]

theorem neg1_preserves_oracle :
    neg1EnvelopeExceedsBudget.vars = positiveSpec.vars ∧
    neg1EnvelopeExceedsBudget.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2ExpandUnderSwapPressure.vars = positiveSpec.vars ∧
    neg2ExpandUnderSwapPressure.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3SingleColdEvictsHotCore.vars = positiveSpec.vars ∧
    neg3SingleColdEvictsHotCore.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4StagingWarRace.vars = positiveSpec.vars ∧
    neg4StagingWarRace.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5ZeroUlpDropsPrefill.vars = positiveSpec.vars ∧
    neg5ZeroUlpDropsPrefill.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6PrefillDropsTop1Needle.vars = positiveSpec.vars ∧
    neg6PrefillDropsTop1Needle.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7SpeculativeSpinePruned.vars = positiveSpec.vars ∧
    neg7SpeculativeSpinePruned.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg8_preserves_oracle :
    neg8PrefetchEvictsHotCore.vars = positiveSpec.vars ∧
    neg8PrefetchEvictsHotCore.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_belady_moe_envelope_residency_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsBeladyMoeEnvelopeResidencySpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1EnvelopeExceedsBudget,
      neg2ExpandUnderSwapPressure,
      neg3SingleColdEvictsHotCore,
      neg4StagingWarRace,
      neg5ZeroUlpDropsPrefill,
      neg6PrefillDropsTop1Needle,
      neg7SpeculativeSpinePruned,
      neg8PrefetchEvictsHotCore ]
  deltaBase := some "ics_belady_moe_envelope_residency_base"

end Kontinuum.QuintProjection.IcsBeladyMoeEnvelopeResidency
