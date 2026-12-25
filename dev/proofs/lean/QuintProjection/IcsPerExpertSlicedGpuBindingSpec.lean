import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 31:
Per-Expert Sliced Active-Only `MTLBuffer` Binding & IOGPU Wired-Footprint
Collapse (`IcsPerExpertSlicedGpuBindingSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsPerExpertSlicedGpuBinding

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure SlicedGpuState where
  nLayers              : Nat
  nExperts             : Nat
  topK                 : Nat
  capPerLayer          : Nat
  wholeFileChunksBound : Nat
  monolithicExpsBound  : Nat
  liveResidentSlices   : Nat
  quarantinedSlices    : Nat
  submitEpoch          : Nat
  completedEpoch       : Nat
  inFlightTickets      : Nat
  wiredMb              : Nat
  wiredCapMb           : Nat
  coarseChunkErr       : Nat
  monolithicExpsErr    : Nat
  capBelowTopkErr      : Nat
  capAboveBurstErr     : Nat
  prematurePurgeErr    : Nat
  unalignedOffsetErr   : Nat
  coldOverflowErr      : Nat

inductive SlicedGpuEffect where
  | bindDenseDedicated
  | bindActiveExpertsDecode
  | retireEvictedSliceInflight
  | completeTicketAndDrain
  | runPrefillMicroWave
  | closeSessionReleaseAll

def slicedGpuInv (s : SlicedGpuState) : Prop :=
  s.wholeFileChunksBound = 0 ∧
  s.monolithicExpsBound = 0 ∧
  s.topK ≤ s.capPerLayer ∧
  s.capPerLayer ≤ s.topK * 3 ∧
  s.liveResidentSlices ≤ s.nLayers * s.capPerLayer ∧
  s.completedEpoch ≤ s.submitEpoch ∧
  s.wiredMb ≤ s.wiredCapMb ∧
  s.coarseChunkErr = 0 ∧
  s.monolithicExpsErr = 0 ∧
  s.capBelowTopkErr = 0 ∧
  s.capAboveBurstErr = 0 ∧
  s.prematurePurgeErr = 0 ∧
  s.unalignedOffsetErr = 0 ∧
  s.coldOverflowErr = 0

def slicedGpuAuth (s : SlicedGpuState) : SlicedGpuEffect → Prop
  | .bindDenseDedicated =>
      s.wholeFileChunksBound = 0 ∧
      s.monolithicExpsBound = 0
  | .bindActiveExpertsDecode =>
      s.wholeFileChunksBound = 0 ∧
      s.monolithicExpsBound = 0 ∧
      s.liveResidentSlices + 8 ≤ s.nLayers * s.capPerLayer ∧
      s.wiredMb + 26 ≤ s.wiredCapMb
  | .retireEvictedSliceInflight =>
      s.inFlightTickets ≥ 1 ∧
      s.liveResidentSlices ≥ 8 ∧
      s.wiredMb ≥ 26
  | .completeTicketAndDrain =>
      s.inFlightTickets ≥ 1 ∧
      s.completedEpoch < s.submitEpoch
  | .runPrefillMicroWave =>
      s.inFlightTickets = 0 ∧
      s.liveResidentSlices ≤ s.nLayers * s.capPerLayer ∧
      s.wiredMb ≤ s.wiredCapMb
  | .closeSessionReleaseAll =>
      s.inFlightTickets = 0

def slicedGpuStep (s : SlicedGpuState) : SlicedGpuEffect → SlicedGpuState
  | .bindDenseDedicated =>
      { s with wholeFileChunksBound := 0, monolithicExpsBound := 0 }
  | .bindActiveExpertsDecode =>
      { s with
        liveResidentSlices := s.liveResidentSlices + 8,
        wiredMb := s.wiredMb + 26,
        submitEpoch := s.submitEpoch + 1,
        inFlightTickets := s.inFlightTickets + 1 }
  | .retireEvictedSliceInflight =>
      { s with
        liveResidentSlices := s.liveResidentSlices - 8,
        quarantinedSlices := s.quarantinedSlices + 8,
        wiredMb := s.wiredMb - 26 }
  | .completeTicketAndDrain =>
      { s with
        completedEpoch := s.submitEpoch,
        inFlightTickets := 0,
        quarantinedSlices := 0 }
  | .runPrefillMicroWave =>
      { s with
        submitEpoch := s.submitEpoch + 1,
        completedEpoch := s.submitEpoch + 1 }
  | .closeSessionReleaseAll =>
      { s with
        liveResidentSlices := 0,
        quarantinedSlices := 0,
        wiredMb := 0 }

def slicedGpuInit : SlicedGpuState :=
  { nLayers              := 30,
    nExperts             := 128,
    topK                 := 8,
    capPerLayer          := 24,
    wholeFileChunksBound := 0,
    monolithicExpsBound  := 0,
    liveResidentSlices   := 0,
    quarantinedSlices    := 0,
    submitEpoch          := 0,
    completedEpoch       := 0,
    inFlightTickets      := 0,
    wiredMb              := 1804,
    wiredCapMb           := 4901,
    coarseChunkErr       := 0,
    monolithicExpsErr    := 0,
    capBelowTopkErr      := 0,
    capAboveBurstErr     := 0,
    prematurePurgeErr    := 0,
    unalignedOffsetErr   := 0,
    coldOverflowErr      := 0 }

@[instance_reducible]
def slicedGpuProtocol : Protocol SlicedGpuState SlicedGpuEffect where
  inv := slicedGpuInv
  authorized := slicedGpuAuth
  transition := fun s e s' => s' = slicedGpuStep s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with
      ⟨hWc, hMe, hKc, hC3, hLiv, hEp, hWm, hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩
    cases e <;> dsimp only [slicedGpuStep, slicedGpuInv, slicedGpuAuth] at hAuth ⊢
    all_goals
      refine ⟨by omega, by omega, by omega, by omega, by omega, by omega, by omega,
              hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩

theorem slicedGpuInit_inv : slicedGpuInv slicedGpuInit := by
  dsimp only [slicedGpuInv, slicedGpuInit]
  refine ⟨rfl, rfl, by omega, by omega, by omega, by omega, by omega,
          rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem slicedGpu_trace_soundness
    {s0 s1 : SlicedGpuState} {tr : List SlicedGpuEffect}
    (hinit : slicedGpuProtocol.inv s0)
    (htr : AuthorizedTrace slicedGpuProtocol.toEffectSystem s0 tr s1) :
    slicedGpuInv s1 :=
  slicedGpuProtocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Positive Model + 7 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathPerExpertSlicedWiredCollapseRun",
            steps :=
              [ .call "bindDenseDedicated" [],
                .call "bindActiveExpertsDecode" [],
                .call "retireEvictedSliceInflight" [],
                .call "completeTicketAndDrain" [],
                .call "runPrefillMicroWave" [],
                .call "closeSessionReleaseAll" [],
                .expect (.conj
                  [ (v "wholeFileChunksBound").eq (.int 0),
                    (v "monolithicExpsBound").eq (.int 0),
                    (v "liveResidentSlices").eq (.int 0),
                    (v "quarantinedSlices").eq (.int 0),
                    (v "wiredMb").le (v "wiredCapMb"),
                    (v "coarseChunkErr").eq (.int 0),
                    (v "monolithicExpsErr").eq (.int 0),
                    (v "capBelowTopkErr").eq (.int 0),
                    (v "capAboveBurstErr").eq (.int 0),
                    (v "prematurePurgeErr").eq (.int 0),
                    (v "unalignedOffsetErr").eq (.int 0),
                    (v "coldOverflowErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "perExpertSlicedWiredAndEpochInv",
            expr := .conj
              [ (v "wholeFileChunksBound").eq (.int 0),
                (v "monolithicExpsBound").eq (.int 0),
                (v "topK").le (v "capPerLayer"),
                (v "capPerLayer").le (.int 24),
                (v "liveResidentSlices").le (.int 720),
                (v "completedEpoch").le (v "submitEpoch"),
                (v "wiredMb").le (v "wiredCapMb") ] },
          { name := "zeroPerExpertSlicedFaultsInv",
            expr := .conj
              [ (v "coarseChunkErr").eq (.int 0),
                (v "monolithicExpsErr").eq (.int 0),
                (v "capBelowTopkErr").eq (.int 0),
                (v "capAboveBurstErr").eq (.int 0),
                (v "prematurePurgeErr").eq (.int 0),
                (v "unalignedOffsetErr").eq (.int 0),
                (v "coldOverflowErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "bindDenseDedicated",
            guards :=
              [ (v "wholeFileChunksBound").eq (.int 0),
                (v "monolithicExpsBound").eq (.int 0) ],
            updates :=
              [ ("wholeFileChunksBound", .int 0),
                ("monolithicExpsBound", .int 0) ] },
          { name := "bindActiveExpertsDecode",
            guards :=
              [ (v "wholeFileChunksBound").eq (.int 0),
                (v "monolithicExpsBound").eq (.int 0),
                (v "liveResidentSlices").le (.int 712),
                (v "wiredMb").le (.int 4875),
                (v "submitEpoch").lt (.int 64) ],
            updates :=
              [ ("liveResidentSlices", (v "liveResidentSlices").add (.int 8)),
                ("wiredMb", (v "wiredMb").add (.int 26)),
                ("submitEpoch", (v "submitEpoch").add (.int 1)),
                ("inFlightTickets", (v "inFlightTickets").add (.int 1)) ] },
          { name := "retireEvictedSliceInflight",
            guards :=
              [ (v "inFlightTickets").ge (.int 1),
                (v "liveResidentSlices").ge (.int 8),
                (v "wiredMb").ge (.int 26) ],
            updates :=
              [ ("liveResidentSlices", (v "liveResidentSlices").sub (.int 8)),
                ("quarantinedSlices", (v "quarantinedSlices").add (.int 8)),
                ("wiredMb", (v "wiredMb").sub (.int 26)) ] },
          { name := "completeTicketAndDrain",
            guards :=
              [ (v "inFlightTickets").ge (.int 1),
                (v "completedEpoch").lt (v "submitEpoch") ],
            updates :=
              [ ("completedEpoch", v "submitEpoch"),
                ("inFlightTickets", .int 0),
                ("quarantinedSlices", .int 0) ] },
          { name := "runPrefillMicroWave",
            guards :=
              [ (v "inFlightTickets").eq (.int 0),
                (v "liveResidentSlices").le (.int 720),
                (v "wiredMb").le (v "wiredCapMb"),
                (v "submitEpoch").lt (.int 64) ],
            updates :=
              [ ("submitEpoch", (v "submitEpoch").add (.int 1)),
                ("completedEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "closeSessionReleaseAll",
            guards := [(v "inFlightTickets").eq (.int 0)],
            updates :=
              [ ("liveResidentSlices", .int 0),
                ("quarantinedSlices", .int 0),
                ("wiredMb", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "nLayers",              ty := .int, init := .int 30 },
          { name := "nExperts",             ty := .int, init := .int 128 },
          { name := "topK",                 ty := .int, init := .int 8 },
          { name := "capPerLayer",          ty := .int, init := .int 24 },
          { name := "wholeFileChunksBound", ty := .int, init := .int 0 },
          { name := "monolithicExpsBound",  ty := .int, init := .int 0 },
          { name := "liveResidentSlices",   ty := .int, init := .int 0 },
          { name := "quarantinedSlices",    ty := .int, init := .int 0 },
          { name := "submitEpoch",          ty := .int, init := .int 0 },
          { name := "completedEpoch",       ty := .int, init := .int 0 },
          { name := "inFlightTickets",      ty := .int, init := .int 0 },
          { name := "wiredMb",              ty := .int, init := .int 1804 },
          { name := "wiredCapMb",           ty := .int, init := .int 4901 },
          { name := "coarseChunkErr",       ty := .int, init := .int 0 },
          { name := "monolithicExpsErr",    ty := .int, init := .int 0 },
          { name := "capBelowTopkErr",      ty := .int, init := .int 0 },
          { name := "capAboveBurstErr",     ty := .int, init := .int 0 },
          { name := "prematurePurgeErr",    ty := .int, init := .int 0 },
          { name := "unalignedOffsetErr",   ty := .int, init := .int 0 },
          { name := "coldOverflowErr",      ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_per_expert_sliced_gpu_binding_spec")

def neg1CoarseChunkLeaksColdExperts : QntSpec :=
  positiveSpec.deriveMutant "neg1_coarse_256mb_chunk_leaks_cold_experts"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugBindDenseTensorInsideCoarse256MbChunk",
          guards := [(v "coarseChunkErr").eq (.int 0)],
          updates := [("coarseChunkErr", .int 1), ("wholeFileChunksBound", .int 1)] } ]

def neg2MonolithicExpsBoundWithSlicedCert : QntSpec :=
  positiveSpec.deriveMutant "neg2_monolithic_exps_bound_with_sliced_cert"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugBindMonolithicExpsTensorWhileClaimingSliced",
          guards := [(v "monolithicExpsErr").eq (.int 0)],
          updates := [("monolithicExpsErr", .int 1), ("monolithicExpsBound", .int 1)] } ]

def neg3CapBelowTopkThrash : QntSpec :=
  positiveSpec.deriveMutant "neg3_cap_below_topk_causes_thrash"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugSetPerLayerCapBelowTopK",
          guards := [(v "capBelowTopkErr").eq (.int 0)],
          updates := [("capBelowTopkErr", .int 1), ("capPerLayer", .int 7)] } ]

def neg4CapAboveBurstCeiling : QntSpec :=
  positiveSpec.deriveMutant "neg4_cap_above_3k_burst_ceiling"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugSetPerLayerCapAboveThreeTimesTopK",
          guards := [(v "capAboveBurstErr").eq (.int 0)],
          updates := [("capAboveBurstErr", .int 1), ("capPerLayer", .int 32)] } ]

def neg5PrematureInflightPurge : QntSpec :=
  positiveSpec.deriveMutant "neg5_premature_inflight_slice_purge_uaf"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugPurgeSliceBeforeCommandBufferCompletes",
          guards := [(v "prematurePurgeErr").eq (.int 0)],
          updates := [("prematurePurgeErr", .int 1)] } ]

def neg6UnalignedSliceOffsetCorruptsQ4 : QntSpec :=
  positiveSpec.deriveMutant "neg6_unaligned_nocopy_slice_drops_rel_offset"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugBindExpertSliceWithoutRelativePageOffset",
          guards := [(v "unalignedOffsetErr").eq (.int 0)],
          updates := [("unalignedOffsetErr", .int 1)] } ]

def neg7ColdPrefillOverflowUnreleased : QntSpec :=
  positiveSpec.deriveMutant "neg7_cold_prefill_overflow_unreleased_wired_creep"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugRetainAll128PrefillExpertsAcrossLayers",
          guards := [(v "coldOverflowErr").eq (.int 0)],
          updates :=
            [ ("coldOverflowErr", .int 1),
              ("liveResidentSlices", .int 3840),
              ("wiredMb", .int 14722) ] } ]

theorem neg1_preserves_oracle :
    neg1CoarseChunkLeaksColdExperts.vars = positiveSpec.vars ∧
    neg1CoarseChunkLeaksColdExperts.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2MonolithicExpsBoundWithSlicedCert.vars = positiveSpec.vars ∧
    neg2MonolithicExpsBoundWithSlicedCert.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3CapBelowTopkThrash.vars = positiveSpec.vars ∧
    neg3CapBelowTopkThrash.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4CapAboveBurstCeiling.vars = positiveSpec.vars ∧
    neg4CapAboveBurstCeiling.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5PrematureInflightPurge.vars = positiveSpec.vars ∧
    neg5PrematureInflightPurge.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6UnalignedSliceOffsetCorruptsQ4.vars = positiveSpec.vars ∧
    neg6UnalignedSliceOffsetCorruptsQ4.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7ColdPrefillOverflowUnreleased.vars = positiveSpec.vars ∧
    neg7ColdPrefillOverflowUnreleased.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_per_expert_sliced_gpu_binding_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsPerExpertSlicedGpuBindingSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1CoarseChunkLeaksColdExperts,
      neg2MonolithicExpsBoundWithSlicedCert,
      neg3CapBelowTopkThrash,
      neg4CapAboveBurstCeiling,
      neg5PrematureInflightPurge,
      neg6UnalignedSliceOffsetCorruptsQ4,
      neg7ColdPrefillOverflowUnreleased ]
  deltaBase := some "ics_per_expert_sliced_gpu_binding_base"

end Kontinuum.QuintProjection.IcsPerExpertSlicedGpuBinding
