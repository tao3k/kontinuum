import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 32:
Pre-Wired Contiguous Expert-Slab Pool, Zero-Churn Staging & Dual-Regime
Hot-Core/Probation Eviction (`IcsPreWiredExpertSlabPoolSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsPreWiredExpertSlabPool

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure PreWiredPoolTraceState where
  nLayers                  : Nat
  nExperts                 : Nat
  topK                     : Nat
  capPerLayer              : Nat
  hotCoreCap               : Nat
  wholeFileChunksBound     : Nat
  monolithicExpsBound      : Nat
  dynamicDecodeBufCreates  : Nat
  dynamicDecodeBufDestroys : Nat
  liveResidentSlots        : Nat
  activeWaveSize           : Nat
  submitEpoch              : Nat
  completedEpoch           : Nat
  maxCopiedSlotGpuEpoch    : Nat
  inFlightTickets          : Nat
  wiredMb                  : Nat
  wiredBudgetMb            : Nat
  coarseChunkErr           : Nat
  decodeChurnErr           : Nat
  um2aOverflowErr          : Nat
  copyWarRaceErr           : Nat
  waveOverflowErr          : Nat
  slotAliasErr             : Nat
  monolithicExpsErr        : Nat

inductive PreWiredPoolEffect where
  | allocateContiguousPools
  | stageColdMissesIntoQuiescedSlots
  | submitOverlappedDecodeWave
  | completeTicketAdvanceEpoch
  | runPrefillHotLastWave
  | closeSessionDrainPools

def poolInv (s : PreWiredPoolTraceState) : Prop :=
  s.wholeFileChunksBound = 0 ∧
  s.monolithicExpsBound = 0 ∧
  s.dynamicDecodeBufCreates = 0 ∧
  s.dynamicDecodeBufDestroys = 0 ∧
  s.topK ≤ s.capPerLayer ∧
  s.capPerLayer ≤ s.topK * 4 ∧
  s.hotCoreCap + s.topK = s.capPerLayer ∧
  s.liveResidentSlots ≤ s.nLayers * s.capPerLayer ∧
  s.activeWaveSize ≤ s.capPerLayer ∧
  s.completedEpoch ≤ s.submitEpoch ∧
  s.maxCopiedSlotGpuEpoch ≤ s.completedEpoch ∧
  s.wiredMb ≤ s.wiredBudgetMb ∧
  s.coarseChunkErr = 0 ∧
  s.decodeChurnErr = 0 ∧
  s.um2aOverflowErr = 0 ∧
  s.copyWarRaceErr = 0 ∧
  s.waveOverflowErr = 0 ∧
  s.slotAliasErr = 0 ∧
  s.monolithicExpsErr = 0

def poolAuth (s : PreWiredPoolTraceState) : PreWiredPoolEffect → Prop
  | .allocateContiguousPools =>
      s.wholeFileChunksBound = 0 ∧
      s.monolithicExpsBound = 0 ∧
      s.wiredMb ≤ s.wiredBudgetMb
  | .stageColdMissesIntoQuiescedSlots =>
      s.dynamicDecodeBufCreates = 0 ∧
      s.dynamicDecodeBufDestroys = 0 ∧
      s.completedEpoch ≤ s.submitEpoch ∧
      s.liveResidentSlots ≤ s.nLayers * s.capPerLayer
  | .submitOverlappedDecodeWave =>
      s.wholeFileChunksBound = 0 ∧
      s.monolithicExpsBound = 0 ∧
      s.dynamicDecodeBufCreates = 0 ∧
      s.topK ≤ s.capPerLayer
  | .completeTicketAdvanceEpoch =>
      s.inFlightTickets ≥ 1 ∧
      s.completedEpoch < s.submitEpoch
  | .runPrefillHotLastWave =>
      s.inFlightTickets = 0 ∧
      s.capPerLayer ≤ s.topK * 4 ∧
      s.wiredMb ≤ s.wiredBudgetMb
  | .closeSessionDrainPools =>
      s.inFlightTickets = 0

def poolStep (s : PreWiredPoolTraceState) : PreWiredPoolEffect → PreWiredPoolTraceState
  | .allocateContiguousPools =>
      { s with
        liveResidentSlots := s.nLayers * s.capPerLayer,
        activeWaveSize := 0 }
  | .stageColdMissesIntoQuiescedSlots =>
      { s with
        maxCopiedSlotGpuEpoch := s.completedEpoch,
        activeWaveSize := s.topK }
  | .submitOverlappedDecodeWave =>
      { s with
        submitEpoch := s.submitEpoch + 1,
        inFlightTickets := s.inFlightTickets + 1,
        activeWaveSize := s.topK }
  | .completeTicketAdvanceEpoch =>
      { s with
        completedEpoch := s.submitEpoch,
        inFlightTickets := 0 }
  | .runPrefillHotLastWave =>
      { s with
        submitEpoch := s.submitEpoch + 1,
        completedEpoch := s.submitEpoch + 1,
        maxCopiedSlotGpuEpoch := s.completedEpoch,
        activeWaveSize := s.capPerLayer }
  | .closeSessionDrainPools =>
      { s with
        liveResidentSlots := 0,
        activeWaveSize := 0,
        wiredMb := 0 }

def preWiredPoolInit : PreWiredPoolTraceState :=
  { nLayers                  := 30,
    nExperts                 := 128,
    topK                     := 8,
    capPerLayer              := 28,
    hotCoreCap               := 20,
    wholeFileChunksBound     := 0,
    monolithicExpsBound      := 0,
    dynamicDecodeBufCreates  := 0,
    dynamicDecodeBufDestroys := 0,
    liveResidentSlots        := 0,
    activeWaveSize           := 0,
    submitEpoch              := 0,
    completedEpoch           := 0,
    maxCopiedSlotGpuEpoch    := 0,
    inFlightTickets          := 0,
    wiredMb                  := 4854,
    wiredBudgetMb            := 4901,
    coarseChunkErr           := 0,
    decodeChurnErr           := 0,
    um2aOverflowErr          := 0,
    copyWarRaceErr           := 0,
    waveOverflowErr          := 0,
    slotAliasErr             := 0,
    monolithicExpsErr        := 0 }

@[instance_reducible]
def preWiredPoolProtocol : Protocol PreWiredPoolTraceState PreWiredPoolEffect where
  inv := poolInv
  authorized := poolAuth
  transition := fun s e s' => s' = poolStep s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with
      ⟨hWc, hMe, hDc, hDd, hKc, hC4, hHc, hLiv, hAw, hEp, hCp, hWm,
       hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩
    cases e <;> dsimp only [poolStep, poolInv, poolAuth] at hAuth ⊢
    all_goals
      refine ⟨by omega, by omega, by omega, by omega, by omega, by omega, by omega,
              by omega, by omega, by omega, by omega, by omega,
              hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩

theorem preWiredPoolInit_inv : poolInv preWiredPoolInit := by
  dsimp only [poolInv, preWiredPoolInit]
  refine ⟨rfl, rfl, rfl, rfl, by omega, by omega, by omega, by omega,
          by omega, by omega, by omega, by omega,
          rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem preWiredPool_trace_soundness
    {s0 s1 : PreWiredPoolTraceState} {tr : List PreWiredPoolEffect}
    (hinit : preWiredPoolProtocol.inv s0)
    (htr : AuthorizedTrace preWiredPoolProtocol.toEffectSystem s0 tr s1) :
    poolInv s1 :=
  preWiredPoolProtocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Positive Model + 7 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathPreWiredSlabPoolRun",
            steps :=
              [ .call "allocateContiguousPools" [],
                .call "runPrefillHotLastWave" [],
                .call "stageColdMissesIntoQuiescedSlots" [],
                .call "submitOverlappedDecodeWave" [],
                .call "completeTicketAdvanceEpoch" [],
                .call "closeSessionDrainPools" [],
                .expect (.conj
                  [ (v "wholeFileChunksBound").eq (.int 0),
                    (v "monolithicExpsBound").eq (.int 0),
                    (v "dynamicDecodeBufCreates").eq (.int 0),
                    (v "dynamicDecodeBufDestroys").eq (.int 0),
                    (v "liveResidentSlots").eq (.int 0),
                    (v "wiredMb").le (v "wiredBudgetMb"),
                    (v "maxCopiedSlotGpuEpoch").le (v "completedEpoch"),
                    (v "coarseChunkErr").eq (.int 0),
                    (v "decodeChurnErr").eq (.int 0),
                    (v "um2aOverflowErr").eq (.int 0),
                    (v "copyWarRaceErr").eq (.int 0),
                    (v "waveOverflowErr").eq (.int 0),
                    (v "slotAliasErr").eq (.int 0),
                    (v "monolithicExpsErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "preWiredPoolWiredChurnAndEpochInv",
            expr := .conj
              [ (v "wholeFileChunksBound").eq (.int 0),
                (v "monolithicExpsBound").eq (.int 0),
                (v "dynamicDecodeBufCreates").eq (.int 0),
                (v "dynamicDecodeBufDestroys").eq (.int 0),
                (v "topK").le (v "capPerLayer"),
                (v "capPerLayer").le (.int 32),
                ((v "hotCoreCap").add (v "topK")).eq (v "capPerLayer"),
                (v "liveResidentSlots").le (.int 840),
                (v "activeWaveSize").le (v "capPerLayer"),
                (v "completedEpoch").le (v "submitEpoch"),
                (v "maxCopiedSlotGpuEpoch").le (v "completedEpoch"),
                (v "wiredMb").le (v "wiredBudgetMb") ] },
          { name := "zeroPreWiredPoolFaultsInv",
            expr := .conj
              [ (v "coarseChunkErr").eq (.int 0),
                (v "decodeChurnErr").eq (.int 0),
                (v "um2aOverflowErr").eq (.int 0),
                (v "copyWarRaceErr").eq (.int 0),
                (v "waveOverflowErr").eq (.int 0),
                (v "slotAliasErr").eq (.int 0),
                (v "monolithicExpsErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "allocateContiguousPools",
            guards :=
              [ (v "wholeFileChunksBound").eq (.int 0),
                (v "monolithicExpsBound").eq (.int 0),
                (v "wiredMb").le (v "wiredBudgetMb") ],
            updates :=
              [ ("liveResidentSlots", .int 840),
                ("activeWaveSize", .int 0) ] },
          { name := "stageColdMissesIntoQuiescedSlots",
            guards :=
              [ (v "dynamicDecodeBufCreates").eq (.int 0),
                (v "dynamicDecodeBufDestroys").eq (.int 0),
                (v "completedEpoch").le (v "submitEpoch"),
                (v "liveResidentSlots").le (.int 840) ],
            updates :=
              [ ("maxCopiedSlotGpuEpoch", v "completedEpoch"),
                ("activeWaveSize", v "topK") ] },
          { name := "submitOverlappedDecodeWave",
            guards :=
              [ (v "wholeFileChunksBound").eq (.int 0),
                (v "monolithicExpsBound").eq (.int 0),
                (v "dynamicDecodeBufCreates").eq (.int 0),
                (v "topK").le (v "capPerLayer"),
                (v "submitEpoch").lt (.int 64) ],
            updates :=
              [ ("submitEpoch", (v "submitEpoch").add (.int 1)),
                ("inFlightTickets", (v "inFlightTickets").add (.int 1)),
                ("activeWaveSize", v "topK") ] },
          { name := "completeTicketAdvanceEpoch",
            guards :=
              [ (v "inFlightTickets").ge (.int 1),
                (v "completedEpoch").lt (v "submitEpoch") ],
            updates :=
              [ ("completedEpoch", v "submitEpoch"),
                ("inFlightTickets", .int 0) ] },
          { name := "runPrefillHotLastWave",
            guards :=
              [ (v "inFlightTickets").eq (.int 0),
                (v "capPerLayer").le (.int 32),
                (v "wiredMb").le (v "wiredBudgetMb"),
                (v "submitEpoch").lt (.int 64) ],
            updates :=
              [ ("submitEpoch", (v "submitEpoch").add (.int 1)),
                ("completedEpoch", (v "submitEpoch").add (.int 1)),
                ("maxCopiedSlotGpuEpoch", v "completedEpoch"),
                ("activeWaveSize", v "capPerLayer") ] },
          { name := "closeSessionDrainPools",
            guards := [(v "inFlightTickets").eq (.int 0)],
            updates :=
              [ ("liveResidentSlots", .int 0),
                ("activeWaveSize", .int 0),
                ("wiredMb", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "nLayers",                  ty := .int, init := .int 30 },
          { name := "nExperts",                 ty := .int, init := .int 128 },
          { name := "topK",                     ty := .int, init := .int 8 },
          { name := "capPerLayer",              ty := .int, init := .int 28 },
          { name := "hotCoreCap",               ty := .int, init := .int 20 },
          { name := "wholeFileChunksBound",     ty := .int, init := .int 0 },
          { name := "monolithicExpsBound",      ty := .int, init := .int 0 },
          { name := "dynamicDecodeBufCreates",  ty := .int, init := .int 0 },
          { name := "dynamicDecodeBufDestroys", ty := .int, init := .int 0 },
          { name := "liveResidentSlots",        ty := .int, init := .int 0 },
          { name := "activeWaveSize",           ty := .int, init := .int 0 },
          { name := "submitEpoch",              ty := .int, init := .int 0 },
          { name := "completedEpoch",           ty := .int, init := .int 0 },
          { name := "maxCopiedSlotGpuEpoch",    ty := .int, init := .int 0 },
          { name := "inFlightTickets",          ty := .int, init := .int 0 },
          { name := "wiredMb",                  ty := .int, init := .int 4854 },
          { name := "wiredBudgetMb",            ty := .int, init := .int 4901 },
          { name := "coarseChunkErr",           ty := .int, init := .int 0 },
          { name := "decodeChurnErr",           ty := .int, init := .int 0 },
          { name := "um2aOverflowErr",          ty := .int, init := .int 0 },
          { name := "copyWarRaceErr",           ty := .int, init := .int 0 },
          { name := "waveOverflowErr",          ty := .int, init := .int 0 },
          { name := "slotAliasErr",             ty := .int, init := .int 0 },
          { name := "monolithicExpsErr",        ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_pre_wired_expert_slab_pool_spec")

def neg1CoarseWholeFileChunkLeak : QntSpec :=
  positiveSpec.deriveMutant "neg1_coarse_whole_file_chunk_leak"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugBindCoarse256MbChunkAlongsidePool",
          guards := [(v "coarseChunkErr").eq (.int 0)],
          updates := [("coarseChunkErr", .int 1), ("wholeFileChunksBound", .int 1)] } ]

def neg2DecodeDynamicBufChurn : QntSpec :=
  positiveSpec.deriveMutant "neg2_decode_dynamic_buf_churn"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAllocateDynamicMtlBufferDuringDecode",
          guards := [(v "decodeChurnErr").eq (.int 0)],
          updates := [("decodeChurnErr", .int 1), ("dynamicDecodeBufCreates", .int 1)] } ]

def neg3Um2aWiredCapOverflow : QntSpec :=
  positiveSpec.deriveMutant "neg3_um2a_wired_cap_overflow"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugExceedUm2aWiredBudgetWithOversizedPool",
          guards := [(v "um2aOverflowErr").eq (.int 0)],
          updates := [("um2aOverflowErr", .int 1), ("wiredMb", .int 5237)] } ]

def neg4InflightSlotCopyWarRace : QntSpec :=
  positiveSpec.deriveMutant "neg4_inflight_slot_copy_war_race"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugOverwritePoolSlotBeforeGpuEpochCompletes",
          guards := [(v "copyWarRaceErr").eq (.int 0)],
          updates :=
            [ ("copyWarRaceErr", .int 1),
              ("submitEpoch", .int 5),
              ("completedEpoch", .int 4),
              ("maxCopiedSlotGpuEpoch", .int 5) ] } ]

def neg5OversizedMicroWave : QntSpec :=
  positiveSpec.deriveMutant "neg5_oversized_microwave_breaches_pool_cap"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugEmitMicroWaveLargerThanPoolCap",
          guards := [(v "waveOverflowErr").eq (.int 0)],
          updates := [("waveOverflowErr", .int 1), ("activeWaveSize", .int 29)] } ]

def neg6ResidentSlotAlias : QntSpec :=
  positiveSpec.deriveMutant "neg6_resident_slot_alias_corrupts_weights"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAssignTwoDistinctExpertsToSamePoolSlot",
          guards := [(v "slotAliasErr").eq (.int 0)],
          updates := [("slotAliasErr", .int 1)] } ]

def neg7MonolithicExpsBound : QntSpec :=
  positiveSpec.deriveMutant "neg7_monolithic_exps_bound_with_pool_cert"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugBindMonolithicExpsTensorWhileClaimingPool",
          guards := [(v "monolithicExpsErr").eq (.int 0)],
          updates := [("monolithicExpsErr", .int 1), ("monolithicExpsBound", .int 1)] } ]

theorem neg1_preserves_oracle :
    neg1CoarseWholeFileChunkLeak.vars = positiveSpec.vars ∧
    neg1CoarseWholeFileChunkLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2DecodeDynamicBufChurn.vars = positiveSpec.vars ∧
    neg2DecodeDynamicBufChurn.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3Um2aWiredCapOverflow.vars = positiveSpec.vars ∧
    neg3Um2aWiredCapOverflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4InflightSlotCopyWarRace.vars = positiveSpec.vars ∧
    neg4InflightSlotCopyWarRace.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5OversizedMicroWave.vars = positiveSpec.vars ∧
    neg5OversizedMicroWave.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6ResidentSlotAlias.vars = positiveSpec.vars ∧
    neg6ResidentSlotAlias.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7MonolithicExpsBound.vars = positiveSpec.vars ∧
    neg7MonolithicExpsBound.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_pre_wired_expert_slab_pool_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsPreWiredExpertSlabPoolSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1CoarseWholeFileChunkLeak,
      neg2DecodeDynamicBufChurn,
      neg3Um2aWiredCapOverflow,
      neg4InflightSlotCopyWarRace,
      neg5OversizedMicroWave,
      neg6ResidentSlotAlias,
      neg7MonolithicExpsBound ]
  deltaBase := some "ics_pre_wired_expert_slab_pool_base"

end Kontinuum.QuintProjection.IcsPreWiredExpertSlabPool
